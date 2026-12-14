/// v3.4 학년대별 랭킹 (Python app/rank_groups.py 전체).
///
/// - 학년대(랭킹 그룹)는 난이도 단계(lv1~lv6)와 별개다. 관리자가 이름·개수·학년 연결을 바꾼다(settings.rank_groups).
///   한 학년은 최대 한 학년대에만 속한다. 어느 학년대에도 없는 학년은 [전체]에만 나온다.
/// - 학생의 학년대는 '현재 학년'으로 매번 계산한다.
/// - 랭킹 점수 = 누적 획득 코인(treasure.scoreSql). 같은 코인 = 같은 순위(1,1,3 방식). 같은 순위 안의 표시 순서만
///   별 많은 순 → 먼저 가입한 순.
/// - 교실 대형 화면(/board) 표시 방식: settings.rank_board_mode = bands | rotate | all
library;

import 'package:cg_core/cg_core.dart';
import 'package:shelf/shelf.dart' as shelf;

import 'clock.dart';
import 'db.dart' as db;
import 'event_state.dart' as event_state;
import 'final_results.dart' as final_results;
import 'helpers.dart';
import 'treasure.dart' as treasure;
import 'web.dart';
import 'xlsx.dart' as xlsx;

const List<Map<String, Object?>> defaultGroups = [
  {'key': 'g1', 'name': '초등 저학년', 'grades': ['초1', '초2', '초3']},
  {'key': 'g2', 'name': '초등 고학년', 'grades': ['초4', '초5', '초6']},
  {'key': 'g3', 'name': '중학생', 'grades': ['중1', '중2', '중3']},
  {'key': 'g4', 'name': '고등학생', 'grades': ['고1', '고2', '고3']},
];
const Map<String, String> boardModes = {
  'bands': '(가) 학년대별 나란히',
  'rotate': '(나) 10초마다 학년대 바꿔 보기',
  'all': '(다) 전체 순위',
};
const int rotateSec = 10;
const int boardTopBands = 5;
const int boardTopRotate = 10;
const int maxGroups = 12;
const int nameMax = 20;
const List<String> exportColumns = ['학년대', '순위', '이름', '학년', '랭킹 점수', '별', '완료 미션 수'];
const String exportTitle = '학년대별_최종_순위';
const String noBand = '학년대 없음(전체 순위)';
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

// ---------------------------------------------------------------- 구성 저장

List<String> unassigned([List<Map<String, Object?>>? groups]) {
  groups ??= getGroups();
  final used = {for (final x in groups) ...(x['grades'] as List)};
  return [for (final g in allGrades) if (!used.contains(g)) g];
}

/// 관리자 저장. 이름 1~20자·중복 금지, 학년은 한 학년대에만. 학년대 0개도 허용(전체만 표시).
/// 잘못된 입력은 [PyValueError](한국어 메시지).
List<Map<String, Object?>> saveGroups(Object? items) {
  if (items is! List) throw PyValueError('학년대 목록 형식이 올바르지 않습니다.');
  if (items.length > maxGroups) throw PyValueError('학년대는 최대 $maxGroups개까지 만들 수 있습니다.');
  final out = <Map<String, Object?>>[];
  final seen = <String, String>{};
  final names = <String>{};
  final keys = <String>{};
  for (final x in items) {
    if (x is! Map) throw PyValueError('학년대 목록 형식이 올바르지 않습니다.');
    final name = _cleanName(x['name']);
    if (name.isEmpty) throw PyValueError('학년대 이름을 입력하세요.');
    if (names.contains(name) || name == '전체') throw PyValueError("학년대 이름 '$name' 이(가) 겹칩니다.");
    names.add(name);
    final grades = <String>[];
    final src = pyOr(x['grades'], const []);
    for (final g in (src is List ? src : (src is String ? src.split('') : const []))) {
      if (!allGrades.contains(g)) throw PyValueError('알 수 없는 학년: ${pyStr(g)}');
      final gs = g as String;
      if (seen.containsKey(gs)) {
        throw PyValueError("$gs 이(가) '${seen[gs]}' 와 '$name' 두 학년대에 들어 있습니다. 한 학년은 한 학년대에만 넣을 수 있습니다.");
      }
      if (!grades.contains(gs)) {
        seen[gs] = name;
        grades.add(gs);
      }
    }
    String? key = pyStr(pyOr(x['key'], ''));
    if (!keyRe.hasMatch(key) || keys.contains(key)) key = null;
    out.add({'key': key, 'name': name, 'grades': grades});
    if (key != null) keys.add(key);
  }
  for (final x in out) {
    if (x['key'] == null) {
      x['key'] = _newKey(keys);
      keys.add(x['key'] as String);
    }
  }
  db.setSetting('rank_groups', out);
  return out;
}

String boardMode() {
  final m = db.getSetting('rank_board_mode', 'bands');
  return boardModes.containsKey(m) ? m as String : 'bands';
}

// ---------------------------------------------------------------- 순위 표

List<db.Row> _students() {
  final sc = treasure.scoreSql();
  return db.q('SELECT id,name,grade,$sc AS coins_earned,stars,created_at FROM students WHERE disabled=0 '
      'ORDER BY $sc DESC, stars DESC, created_at ASC, id ASC');
}

List<(int, db.Row)> _ranked(List<db.Row> rows) {
  final out = <(int, db.Row)>[];
  Object? prev;
  var rank = 0;
  var first = true;
  for (var i = 0; i < rows.length; i++) {
    final r = rows[i];
    if (first || r['coins_earned'] != prev) {
      rank = i + 1;
      prev = r['coins_earned'];
      first = false;
    }
    out.add((rank, r));
  }
  return out;
}

Map<String, Object?> _row(int rank, db.Row r, [Object? meId]) {
  final d = <String, Object?>{'rank': rank, 'name': r['name'], 'grade': r['grade'], 'coins': r['coins_earned'], 'stars': r['stars']};
  if (meId != null && r['id'] == meId) d['me'] = true;
  return d;
}

List<T> _take<T>(List<T> l, int? limit) => (limit != null && limit > 0 && l.length > limit) ? l.sublist(0, limit) : l;

/// {groups:[{key,name,grades,count,rows}], all:{count,rows}, unassigned:[학년]}
Map<String, Object?> standings({int? limit, Object? meId}) {
  final groups = getGroups();
  final rows = _students();
  final byGrade = <Object?, Object?>{};
  for (final g in groups) {
    for (final gr in g['grades'] as List) {
      byGrade[gr] = g['key'];
    }
  }
  final allr = _ranked(rows);
  final outGroups = <Map<String, Object?>>[];
  for (final g in groups) {
    final mine = _ranked([for (final r in rows) if (byGrade[r['grade']] == g['key']) r]);
    outGroups.add({
      'key': g['key'], 'name': g['name'], 'grades': g['grades'], 'count': mine.length,
      'rows': [for (final (k, r) in _take(mine, limit)) _row(k, r, meId)],
    });
  }
  return {
    'groups': outGroups,
    'all': {'count': allr.length, 'rows': [for (final (k, r) in _take(allr, limit)) _row(k, r, meId)]},
    'unassigned': unassigned(groups),
  };
}

(Map<Object?, int>, int) _doneCounts() {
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

/// 관리자 대시보드: 학년대별 참가 인원·평균 완료 미션(현재 활성 미션 기준)·1위.
List<Map<String, Object?>> stats() {
  final groups = getGroups();
  final rows = _students();
  final (done, total) = _doneCounts();
  final out = <Map<String, Object?>>[];
  for (final g in [...groups, <String, Object?>{'key': null, 'name': '전체', 'grades': null}]) {
    final grades = g['grades'] as List?;
    final mine = [for (final r in rows) if (grades == null || grades.contains(r['grade'])) r];
    final ranked = _ranked(mine);
    final firsts = [for (final (k, r) in ranked) if (k == 1 && (r['coins_earned'] as num) > 0) r['name']];
    final sumDone = mine.fold<int>(0, (s, r) => s + (done[r['id']] ?? 0));
    out.add({
      'key': g['key'], 'name': g['name'], 'grades': grades, 'count': mine.length,
      'avg_done': mine.isNotEmpty ? pyRoundTo(sumDone / mine.length, 1) : 0,
      'mission_total': total, 'first': firsts.isNotEmpty ? firsts.first : null,
      'first_coins': firsts.isNotEmpty ? ranked.first.$2['coins_earned'] : null,
      'first_ties': firsts.length > 1 ? firsts.length - 1 : 0,
    });
  }
  return out;
}

List<List<Object?>> exportRows() {
  final groups = getGroups();
  final rows = _students();
  final (done, _) = _doneCounts();
  final out = <List<Object?>>[];
  List<Object?> line(String band, int k, db.Row r) =>
      [band, k, r['name'], r['grade'], r['coins_earned'], r['stars'], done[r['id']] ?? 0];
  for (final g in groups) {
    final gs = g['grades'] as List;
    for (final (k, r) in _ranked([for (final r in rows) if (gs.contains(r['grade'])) r])) {
      out.add(line(g['name'] as String, k, r));
    }
  }
  final used = {for (final g in groups) ...(g['grades'] as List)};
  for (final (k, r) in _ranked(rows)) {
    if (!used.contains(r['grade'])) out.add(line(noBand, k, r));
  }
  return out;
}

/// 엑셀 수식 실행 방지: = + - @ 로 시작하는 글자 값 앞에 ' 를 붙인다.
Object? _csvSafe(Object? v) {
  if (v is String && v.isNotEmpty && '=+-@'.contains(v[0])) return "'$v";
  return v;
}

String _csvRow(List<Object?> cells) {
  String cell(Object? v) {
    final s = v == null ? '' : pyStr(v);
    if (s.contains(',') || s.contains('"') || s.contains('\n') || s.contains('\r')) return '"${s.replaceAll('"', '""')}"';
    return s;
  }

  return '${cells.map(cell).join(',')}\r\n';
}

String exportCsv() {
  final sb = StringBuffer('﻿');
  sb.write(_csvRow(exportColumns));
  for (final row in exportRows()) {
    sb.write(_csvRow([for (final v in row) _csvSafe(v)]));
  }
  return sb.toString();
}

List<int> exportXlsx() => xlsx.xlsxBytes('학년대별 최종 순위', exportColumns, [
      for (final row in exportRows()) [for (final v in row) _csvSafe(v)]
    ], widths: const [22, 7, 16, 8, 11, 7, 12], freezeHeader: true);

String _disposition(String ext) =>
    "attachment; filename=rank_by_band.$ext; filename*=UTF-8''${Uri.encodeComponent(exportTitle)}.$ext";

// ---------------------------------------------------------------- 라우트

void register(App app) {
  app.get('/api/ranking/bands', (req) {
    final board = req.arg('board') == '1';
    final st = board ? null : currentStudent(req);
    if (!board && !truthy(db.getSetting('show_ranking_to_students', true))) return err('랭킹이 공개되지 않았어요.', 403);
    final n = pyInt(pyOr(db.getSetting('ranking_size', 20), 20));
    final mode = boardMode();
    var isFinal = false;
    Map<String, Object?> data;
    if (board) {
      final limit = mode == 'bands' ? boardTopBands : (mode == 'rotate' ? boardTopRotate : (n > 30 ? n : 30));
      data = standings(limit: limit);
      // v3.6: [행사 종료] 후 최종 순위가 확정되면 대형 화면은 확정 순위(이후 코인 조정과 무관)를 보여준다
      if (event_state.isEnded()) {
        final snap = final_results.maybeFinalize();
        if (snap != null) {
          isFinal = true;
          List<Map<String, Object?>> cut(List rows) => [
                for (final r in _take(rows, limit))
                  {'rank': r['rank'], 'name': r['name'], 'grade': r['grade'], 'coins': r['coins'], 'stars': r['stars']}
              ];
          final all = snap['all'] as List;
          data = {
            'groups': [
              for (final b in snap['bands'] as List)
                {'key': b['key'], 'name': b['name'], 'grades': b['grades'], 'count': (b['rows'] as List).length, 'rows': cut(b['rows'] as List)}
            ],
            'all': {'count': all.length, 'rows': cut(all)},
          };
        }
      }
    } else {
      data = standings(limit: n, meId: st?['id']);
    }
    Map<String, Object?>? me;
    if (st != null) {
      final pos = position(st['id'])!;
      me = {
        'name': st['name'], 'coins': treasure.scoreOf(st), 'group_key': pos['group_key'],
        'group_name': pos['group_name'], 'rank': pos['rank'], 'overall_rank': pos['overall_rank'],
      };
    }
    return jsonResponse({
      'ok': true, 'board': board, 'mode': mode, 'mode_label': boardModes[mode], 'rotate_sec': rotateSec,
      'groups': data['groups'], 'all': data['all'], 'total': (data['all'] as Map)['count'], 'me': me,
      'event_name': db.getSetting('event_name', ''), 'final': isFinal, 'updated': now(),
    });
  });

  app.get('/api/admin/rank_groups', adminRequired((req) {
    final groups = getGroups();
    return jsonResponse({
      'ok': true, 'groups': groups, 'unassigned': unassigned(groups), 'grades': allGrades,
      'grade_groups': [for (final (nm, gs) in gradeGroups) {'name': nm, 'grades': gs}],
      'board_mode': boardMode(),
      'board_modes': [for (final e in boardModes.entries) {'key': e.key, 'name': e.value}],
    });
  }));

  app.post('/api/admin/rank_groups', adminRequired((req) {
    final b = req.body();
    final msg = <String>[];
    if (b.containsKey('board_mode')) {
      if (!boardModes.containsKey(b['board_mode'])) return err('교실 화면 표시 방식이 올바르지 않습니다.');
      db.setSetting('rank_board_mode', b['board_mode']);
      msg.add('교실 화면 표시 방식을 저장했습니다.');
    }
    if (b.containsKey('groups')) {
      final List<Map<String, Object?>> groups;
      try {
        groups = saveGroups(b['groups']);
      } on PyValueError catch (e) {
        return err(e.message);
      }
      db.logAdmin('rank_groups', pyDumps(groups));
      final left = unassigned(groups);
      msg.add('랭킹 학년대를 저장했습니다. 학생 순위에 바로 반영됩니다.'
          '${left.isNotEmpty ? ' 어느 학년대에도 없는 학년(전체 순위에만 표시): ${left.join(', ')}' : ''}');
    }
    final groups = getGroups();
    return jsonResponse({
      'ok': true, 'groups': groups, 'unassigned': unassigned(groups), 'board_mode': boardMode(),
      'message': msg.isNotEmpty ? msg.join(' ') : '변경 사항이 없습니다.',
    });
  }));

  app.get('/api/admin/rank_groups/stats', adminRequired((req) => jsonResponse(
      {'ok': true, 'bands': stats(), 'board_mode': boardMode(), 'board_mode_label': boardModes[boardMode()]})));

  app.get('/api/admin/rank_groups/export.csv', adminRequired((req) => textResponse(
      exportCsv(), 'text/csv; charset=utf-8', headers: {'content-disposition': _disposition('csv')})));

  app.get('/api/admin/rank_groups/export.xlsx', adminRequired((req) => shelf.Response.ok(exportXlsx(), headers: {
        'content-type': 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
        'content-disposition': _disposition('xlsx'),
      })));
}
