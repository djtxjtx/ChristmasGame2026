/// v3.6 최종 순위 확정 · 시상 화면 · 시상 명단 · 최종 결과 Excel · 완주 인증서 · 행사 결과 백업 zip
/// (Python app/final_results.py 전체).
///
/// - 최종 순위는 [행사 종료] 후 보상 유예가 끝난 시점에 한 번 저장(final_snapshots)한다.
///   이후 코인을 조정해도 확정 순위는 바뀌지 않고, [최종 순위 다시 계산]을 누를 때만 다시 확정(admin_log 기록).
/// - 시상 공개 순서: 학년대마다 3위 → 2위 → 1위 (같은 코인 = 같은 순위, 동점자는 함께 공개). 0점은 시상 대상 아님.
/// - 내보내기에는 학생 개인정보 중 이름·학년만 넣는다(비밀번호·로그인 토큰·PIN 절대 없음).
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:cg_core/cg_core.dart';
import 'package:path/path.dart' as p;
import 'package:shelf/shelf.dart' as shelf;

import 'clock.dart';
import 'db.dart' as db;
import 'event_state.dart' as event_state;
import 'helpers.dart';
import 'levels.dart' as levels;
import 'promo.dart' as promo;
import 'rank_groups.dart' as rank_groups;
import 'treasure.dart' as treasure;
import 'web.dart';
import 'xlsx.dart';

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

const Map<String, int> certLimits = {'certificate_title': 30, 'certificate_text': 120, 'certificate_date': 30};
const int awardTop = 3;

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

/// (스냅숏, 확정본인지)
(Map<String, Object?>, bool) currentOrLive() {
  final s = maybeFinalize();
  return s != null ? (s, true) : (compute(), false);
}

// ---------------------------------------------------------------- 시상 공개 순서

List<Map<String, Object?>> _rowsOf(Map b) => (b['rows'] as List).cast<Map>().map((m) => Map<String, Object?>.from(m)).toList();
List<Map> _bandsOf(Map<String, Object?> snap) => (snap['bands'] as List).cast<Map>();

List<Map<String, Object?>> _winners(Map b) =>
    [for (final r in _rowsOf(b)) if ((r['rank'] as num) <= awardTop && (r['coins'] as num) > 0) r];

/// [{band, band_key, rank, names:[{name,grade,coins,stars}]}] — 학년대마다 3위 → 2위 → 1위.
List<Map<String, Object?>> awardSteps(Map<String, Object?> snap) {
  final steps = <Map<String, Object?>>[];
  for (final b in _bandsOf(snap)) {
    final winners = _winners(b);
    final ranks = {for (final r in winners) r['rank'] as num}.toList()..sort((a, c) => c.compareTo(a));
    for (final rk in ranks) {
      steps.add({
        'band': b['name'], 'band_key': b['key'], 'rank': rk,
        'names': [
          for (final r in winners)
            if (r['rank'] == rk) {'name': r['name'], 'grade': r['grade'], 'coins': r['coins'], 'stars': r['stars']}
        ],
      });
    }
  }
  return steps;
}

int _stepSetting() => tryInt(pyOr(db.getSetting('awards_step', 0), 0)) ?? 0;

Map<String, Object?> awardsState() {
  final snap = latest();
  if (snap == null) return {'ready': false, 'message': '최종 순위가 아직 확정되지 않았어요'};
  final steps = awardSteps(snap);
  var n = _stepSetting();
  n = n < 0 ? 0 : (n > steps.length ? steps.length : n);
  final bands = [
    for (final b in _bandsOf(snap))
      {'key': b['key'], 'name': b['name'], 'empty': !_rowsOf(b).any((r) => (r['coins'] as num) > 0)}
  ];
  return {
    'ready': true, 'total': steps.length, 'shown': n, 'steps': steps.sublist(0, n), 'bands': bands,
    'next': n < steps.length ? {'band': steps[n]['band'], 'rank': steps[n]['rank']} : null,
    'event_name': db.getSetting('event_name', ''),
  };
}

int? awardsNext() {
  final snap = latest();
  if (snap == null) return null;
  final total = awardSteps(snap).length;
  return db.tx((c) {
    var n = _stepSetting() + 1;
    if (n > total) n = total;
    db.setSetting('awards_step', n, c);
    return n;
  });
}

// ---------------------------------------------------------------- 인쇄 공통

String _e(Object? v) => htmlEscape(v == null ? '' : pyStr(v));

String _promoHtml() {
  final slot = promo.resolveSlots(['print_card'], variant: 'p')['print_card'] as Map;
  if (slot['mode'] == 'hidden') return '';
  final parts = <String>[];
  for (final it in (slot['items'] as List? ?? const []).cast<Map>()) {
    var inner = '';
    if (truthy(it['logo'])) inner += '<img src="${_e(it['logo'])}" alt="${_e(pyOr(it['alt'], ''))}">';
    if (truthy(it['show_name']) && truthy(it['name'])) inner += '<span class="pn">${_e(it['name'])}</span>';
    if (truthy(it['text'])) inner += '<span class="pt">${_e(it['text'])}</span>';
    parts.add('<div class="pi">$inner</div>');
  }
  final label = slot['mode'] == 'sponsors' ? '<span class="pl">협찬</span>' : '';
  return '<div class="promo">$label${parts.join()}</div>';
}

String _hostsHtml(Map<String, Object?> ev) {
  var out = '';
  for (final (logoK, textK) in const [('host_logo', 'host_text'), ('organizer_logo', 'organizer_text'), ('academy_logo', 'academy_name')]) {
    if (truthy(ev[logoK]) || truthy(ev[textK])) {
      final img = truthy(ev[logoK]) ? '<img src="${_e(ev[logoK])}" alt="">' : '';
      out += '<span class="host">$img${_e(pyOr(ev[textK], ''))}</span>';
    }
  }
  return out;
}

const printCss = '''
*{box-sizing:border-box} body{font-family:'Malgun Gothic','Apple SD Gothic Neo',sans-serif;margin:0;color:#222}
.noprint{padding:10px;background:#fff8d6;border-bottom:1px solid #e5d48a}
@media print{.noprint{display:none}}
.promo{display:flex;flex-wrap:wrap;gap:8px;align-items:center;justify-content:center;margin-top:6mm}
.promo .pl{font-size:10px;color:#666;border:1px solid #bbb;border-radius:6px;padding:0 4px}
.promo .pi{display:flex;align-items:center;gap:4px}.promo img{max-height:12mm;max-width:30mm;object-fit:contain}
.promo .pn,.promo .pt{font-size:11px}
.host{display:inline-flex;align-items:center;gap:4px;margin:0 6px;font-size:12px}.host img{max-height:10mm;max-width:25mm}
''';

String awardsPrintHtml(Map<String, Object?> snap, bool live) {
  final ev = promo.eventInfo('p');
  final blocks = <String>[];
  for (final b in _bandsOf(snap)) {
    final winners = _winners(b);
    String body;
    if (winners.isNotEmpty) {
      final trs = winners
          .map((r) => '<tr><td class="rk">${r['rank']}위</td><td>${_e(r['name'])}</td><td>${_e(r['grade'])}</td>'
              '<td class="n">${r['coins']}</td><td class="n">${r['stars']}</td><td class="n">${r['done']}</td></tr>')
          .join();
      final ties = winners.length > {for (final r in winners) r['rank']}.length;
      body = '<table><thead><tr><th>순위</th><th>이름</th><th>학년</th><th>랭킹 점수</th><th>별</th><th>완료 미션</th></tr></thead>'
          '<tbody>$trs</tbody></table>${ties ? '<p class="tie">※ 같은 점수는 같은 순위(동점자 포함)</p>' : ''}';
    } else {
      body = '<p class="empty">아직 기록이 없어요</p>';
    }
    blocks.add('<section><h2>${_e(b['name'])}</h2>$body</section>');
  }
  final note = !live ? '' : '<p class="warn">⚠ 최종 순위가 아직 확정되지 않아 지금 기록으로 만든 명단입니다.</p>';
  final at = strftime('%Y-%m-%d %H:%M', (pyOr(snap['at'], null) as num?)?.toDouble() ?? now());
  return '''<!doctype html><html lang="ko"><head><meta charset="utf-8"><title>시상 명단</title><style>$printCss
@page{size:A4;margin:10mm} .sheet{padding:6mm} h1{text-align:center;margin:0 0 2mm;font-size:22px}
.sub{text-align:center;color:#555;margin:0 0 4mm;font-size:12px} .warn{color:#b00;text-align:center;font-weight:bold}
.grid{display:grid;grid-template-columns:1fr 1fr;gap:4mm} section{border:1px solid #ccc;border-radius:3mm;padding:3mm;break-inside:avoid}
h2{font-size:16px;margin:0 0 2mm} table{width:100%;border-collapse:collapse;font-size:12px}
th,td{border-bottom:1px solid #e3e3e3;padding:1.2mm 1mm;text-align:left} td.n{text-align:right} td.rk{font-weight:bold;white-space:nowrap}
.tie{font-size:10px;color:#666;margin:1mm 0 0} .empty{color:#888} .hosts{text-align:center;margin-top:4mm}
</style></head><body><div class="noprint">A4 한 장으로 인쇄됩니다 (Ctrl+P). <button onclick="print()">인쇄</button></div>
<div class="sheet"><h1>🏆 ${_e(pyOr(ev['event_name'], ''))} 시상 명단</h1><p class="sub">학년대별 1~3위 · 확정 $at</p>$note
<div class="grid">${blocks.join()}</div><div class="hosts">${_hostsHtml(ev)}</div>${_promoHtml()}</div></body></html>''';
}

String certificatesHtml(List<Map<String, Object?>> rows, Object? totalMissions) {
  final ev = promo.eventInfo('p');
  final st = db.allSettings();
  final title = pyOr(st['certificate_title'], certDefaults['certificate_title']);
  final text = pyOr(st['certificate_text'], '');
  final date = pyOr(st['certificate_date'], strftime('%Y년 %m월 %d일').replaceAll(' 0', ' '));
  final hosts = _hostsHtml(ev);
  final promoH = _promoHtml();
  final pages = <String>[];
  for (final r in rows) {
    pages.add('''<div class="cert"><div class="frame">
<p class="ev">${_e(pyOr(ev['event_name'], ''))}</p><h1>${_e(title)}</h1>
<p class="who"><b>${_e(r['name'])}</b> <span>(${_e(r['grade'])})</span></p>
<p class="txt">${_e(text)}</p>
<div class="nums"><div><b>${r['done']}</b><span>완료 미션${truthy(totalMissions) ? ' / $totalMissions' : ''}</span></div>
<div><b>⭐ ${r['stars']}</b><span>받은 별</span></div></div>
<p class="date">${_e(date)}</p><div class="hosts">$hosts</div>$promoH</div></div>''');
  }
  if (pages.isEmpty) pages.add('<p style="padding:20px">인쇄할 학생이 없습니다.</p>');
  return '''<!doctype html><html lang="ko"><head><meta charset="utf-8"><title>미션 완주 인증서</title><style>$printCss
@page{size:A5;margin:0} .cert{width:148mm;height:210mm;padding:8mm;page-break-after:always;break-after:page}
.frame{height:100%;border:3mm double #c0392b;border-radius:4mm;padding:10mm 8mm;text-align:center;display:flex;flex-direction:column;justify-content:space-between}
.ev{font-size:14px;color:#2e7d32;margin:0;font-weight:bold} h1{font-size:30px;margin:2mm 0;color:#c0392b}
.who{font-size:26px;margin:4mm 0} .who span{font-size:16px;color:#555} .txt{font-size:14px;line-height:1.6;margin:0 4mm;word-break:keep-all}
.nums{display:flex;justify-content:center;gap:12mm} .nums div{display:flex;flex-direction:column} .nums b{font-size:26px} .nums span{font-size:12px;color:#555}
.date{font-size:14px;margin:0} .hosts{min-height:6mm}
@media screen{body{background:#ddd} .cert{background:#fff;margin:8px auto;box-shadow:0 0 6px #999}}
</style></head><body><div class="noprint">A5 용지로 ${rows.length}장 인쇄됩니다 (Ctrl+P, 용지 크기 A5). <button onclick="print()">인쇄</button></div>
${pages.join()}</body></html>''';
}

// ---------------------------------------------------------------- Excel (6개 시트)

/// 수식으로 해석될 수 있는 글(=, +, -, @ 로 시작)은 앞에 ' 를 붙인다.
Object? _safe(Object? v) {
  if (v is String && v.isNotEmpty && const ['=', '+', '-', '@'].contains(v[0])) return "'$v";
  return v;
}

String _fmtT(Object? t) => truthy(t) ? strftime('%Y-%m-%d %H:%M', (t as num).toDouble()) : '';

int _cmpNum(Object? a, Object? b) => ((a as num?) ?? 0).compareTo((b as num?) ?? 0);

Uint8List exportXlsx() {
  final (snap, fixed) = currentOrLive();
  final sheets = <XlsxSheet>[];
  void sheet(String title, List<Object?> header, List<List<Object?>> rows, [List<num> widths = const []]) {
    sheets.add(XlsxSheet(title, [header, for (final r in rows) [for (final v in r) _safe(v)]],
        boldHeader: header.length, widths: widths));
  }

  final note = fixed ? '확정 순위' : '확정 전(지금 기록 기준)';
  // ① 학년대별 순위
  final r1 = <List<Object?>>[];
  for (final b in _bandsOf(snap)) {
    for (final r in _rowsOf(b)) {
      r1.add([b['name'], r['rank'], r['name'], r['grade'], r['coins'], r['stars'], r['done']]);
    }
  }
  for (final r in ((snap['no_band'] as List?) ?? const []).cast<Map>()) {
    r1.add([rank_groups.noBand, r['rank'], r['name'], r['grade'], r['coins'], r['stars'], r['done']]);
  }
  sheet('학년대별 순위', ['학년대', '순위', '이름', '학년', '랭킹 점수', '별', '완료 미션 수'], r1, [20, 7, 14, 7, 11, 7, 12]);
  // 첫 시트 I1 에 확정 여부 (머리글 굵게는 A~G 만)
  final first = sheets.first.rows.first;
  first.addAll([null, note]);
  // ② 전체 순위
  sheet('전체 순위', ['순위', '이름', '학년', '랭킹 점수', '별', '완료 미션 수'],
      [for (final r in (snap['all'] as List).cast<Map>()) [r['rank'], r['name'], r['grade'], r['coins'], r['stars'], r['done']]],
      [7, 14, 7, 11, 7, 12]);
  // ③ 학생별 상세 (미션별 별·점수·완료 여부)
  final gorder = db.q('SELECT id,name,active,archived,sort_order FROM games')
    ..sort((a, b) {
      var c = _cmpNum(a['archived'], b['archived']);
      if (c != 0) return c;
      c = _cmpNum(a['sort_order'], b['sort_order']);
      if (c != 0) return c;
      return pyStr(a['name']).compareTo(pyStr(b['name']));
    });
  final comps = <String, db.Row>{
    for (final c in db.q('SELECT student_id,game_id,best_score,best_stars,completed,plays FROM completions'))
      '${c['student_id']}\u0000${c['game_id']}': c
  };
  final r3 = <List<Object?>>[];
  for (final s in db.q('SELECT id,name,grade FROM students WHERE disabled=0 ORDER BY name')) {
    for (final g in gorder) {
      final c = comps['${s['id']}\u0000${g['id']}'];
      if (c == null && (g.t('archived') || !g.t('active'))) continue;
      r3.add([
        s['name'], s['grade'], g['name'], c != null ? c['best_stars'] : 0, c != null ? c['best_score'] : 0,
        (c != null && c.t('completed')) ? '완료' : '미완료', c != null ? c['plays'] : 0,
      ]);
    }
  }
  sheet('학생별 상세', ['이름', '학년', '미션', '최고 별', '최고 점수', '완료 여부', '플레이 수'], r3, [14, 7, 22, 8, 10, 10, 9]);
  // ④ 게임별 통계 (플레이 수, 평균 별, 평균 시간, 단계별)
  const lv = levels.levelKeys;
  final r4 = <List<Object?>>[];
  for (final g in gorder) {
    final ss = db.q("SELECT stars, active_sec, difficulty FROM play_sessions WHERE game_id=? AND preview=0 AND status='completed'", [g['id']]);
    if (ss.isEmpty && (g.t('archived') || !g.t('active'))) continue;
    final n = ss.length;
    final per = {for (final k in lv) k: 0};
    for (final x in ss) {
      if (per.containsKey(x['difficulty'])) per[x['difficulty'] as String] = per[x['difficulty']]! + 1;
    }
    final done = db.q1('SELECT COUNT(*) AS c FROM completions WHERE game_id=? AND completed=1', [g['id']])!['c'];
    num sumOf(String k) => ss.fold<num>(0, (a, x) => a + ((x[k] as num?) ?? 0));
    r4.add([
      g['name'], n, n != 0 ? pyRoundTo(sumOf('stars') / n, 2) : 0, n != 0 ? pyRoundTo(sumOf('active_sec') / n, 1) : 0, done,
      for (final k in lv) per[k],
    ]);
  }
  sheet('게임별 통계', ['미션', '플레이 수', '평균 별', '평균 시간(초)', '완료 학생 수', for (final k in lv) '$k 플레이'], r4, [22, 10, 9, 12, 12]);
  // ⑤ 상품 교환 내역
  const label = {'pending': '대기', 'approved': '승인(미수령)', 'rejected': '거절', 'cancelled': '취소', 'delivered': '수령'};
  final r5 = <List<Object?>>[];
  for (final o in db.q('SELECT o.*, s.name AS sname, s.grade AS sgrade, p.name AS pname FROM orders o '
      'LEFT JOIN students s ON s.id=o.student_id LEFT JOIN products p ON p.id=o.product_id ORDER BY o.id')) {
    final status = o['status'];
    r5.add([
      _fmtT(o['created_at']), pyOr(o['sname'], ''), pyOr(o['sgrade'], ''), pyOr(o['pname'], ''), o['qty'],
      (o['qty'] as num) * (o['price_each'] as num), label[status] ?? status,
      status == 'approved' ? '미수령' : (status == 'delivered' ? '수령' : ''),
      pyOr(o['reject_reason'], ''), _fmtT(o['decided_at']), _fmtT(o['delivered_at']),
    ]);
  }
  sheet('상품 교환 내역', ['신청 시각', '이름', '학년', '상품', '수량', '코인', '상태', '수령 여부', '거절 사유', '승인·거절 시각', '수령 시각'], r5,
      [16, 14, 7, 20, 6, 8, 12, 9, 20, 16, 16]);
  // ⑥ 협찬 노출 통계 (집계 수치만)
  final names = {for (final s in db.q('SELECT id,name FROM sponsors')) s['id']: s['name']};
  final slots = {for (final s in db.q('SELECT key,label FROM promo_slots')) s['key']: s['label']};
  final r6 = [
    for (final pr in db.q('SELECT day,slot,sponsor_id,SUM(count) AS count FROM promo_stats GROUP BY day,slot,sponsor_id ORDER BY day,slot,sponsor_id'))
      [
        pr['day'], slots.containsKey(pr['slot']) ? slots[pr['slot']] : pr['slot'],
        names.containsKey(pr['sponsor_id']) ? names[pr['sponsor_id']] : (!truthy(pr['sponsor_id']) ? '기본 표시' : '(삭제된 협찬사)'),
        pr['count'],
      ]
  ];
  sheet('협찬 노출 통계', ['날짜', '표시 위치', '협찬사', '노출 수'], r6, [12, 30, 20, 10]);
  return buildXlsx(sheets);
}

// ---------------------------------------------------------------- 결과 백업 zip

Uint8List backupZip() {
  final (snap, fixed) = currentOrLive();
  final td = Directory.systemTemp.createTempSync('cg_result_');
  try {
    final dbcopy = p.join(td.path, 'christmas.db');
    db.connect().raw.execute('VACUUM INTO ?', [dbcopy]); // 사용 중에도 안전한 온라인 복사
    final stamp = strftime('%Y%m%d_%H%M');
    final arc = Archive();
    arc.addFile(ArchiveFile.bytes('DB_백업_$stamp.db', File(dbcopy).readAsBytesSync()));
    arc.addFile(ArchiveFile.bytes('최종결과_$stamp.xlsx', exportXlsx()));
    arc.addFile(ArchiveFile.bytes('시상명단_$stamp.html', utf8.encode(awardsPrintHtml(snap, !fixed))));
    arc.addFile(ArchiveFile.bytes(
        '읽어보세요.txt',
        utf8.encode('행사 결과 백업\r\n- DB_백업: 학생 기록 전체(비밀번호는 암호화된 형태). 외부에 공유하지 마세요.\r\n'
            '- 최종결과.xlsx: 순위·미션·교환·협찬 노출 통계(이름·학년만)\r\n- 시상명단.html: 브라우저로 열어 인쇄(PDF 로 저장 가능)\r\n')));
    final out = ZipEncoder().encodeBytes(arc);
    db.tx((c) => db.logAdmin('result_backup', '행사 결과 백업 zip 다운로드', c));
    return out;
  } finally {
    try {
      td.deleteSync(recursive: true);
    } catch (_) {}
  }
}

// ---------------------------------------------------------------- 라우트

String _attach(String nameAscii, String nameKo, String ext) =>
    "attachment; filename=$nameAscii.$ext; filename*=UTF-8''${Uri.encodeComponent(nameKo)}.$ext";

final _digits = RegExp(r'^[0-9]+$');

void register(App app) {
  app.get('/api/admin/final', adminRequired((req) {
    maybeFinalize();
    return jsonResponse({
      'ok': true, 'final': meta(), 'awards': awardsState(),
      'bands': [for (final g in rank_groups.getGroups()) {'key': g['key'], 'name': g['name']}],
      'event': event_state.status(),
      'certificate': {for (final e in certDefaults.entries) e.key: db.getSetting(e.key, e.value)},
    });
  }));

  app.post('/api/admin/final/recalc', adminRequired((req) {
    recalc();
    return jsonResponse({'ok': true, 'final': meta()});
  }));

  app.post('/api/admin/final/certificate', adminRequired((req) {
    final b = req.body();
    // Python 과 같이 순서대로 저장하다가 너무 긴 값을 만나면 거기서 멈춘다(앞의 값은 저장됨).
    final bad = db.tx((c) {
      for (final e in certLimits.entries) {
        if (!b.containsKey(e.key)) continue;
        final v = dropControl(pyStr(pyOr(b[e.key], ''))).trim();
        if (pyLen(v) > e.value) return e.value;
        db.setSetting(e.key, v, c);
      }
      return null;
    });
    if (bad != null) return err('$bad자 이내로 입력하세요.');
    return jsonResponse({'ok': true});
  }));

  app.get('/api/board/awards', (req) {
    maybeFinalize();
    return jsonResponse({...awardsState(), 'ok': true});
  });

  app.post('/api/admin/awards/next', adminRequired((req) {
    maybeFinalize();
    final n = awardsNext();
    if (n == null) return err('최종 순위가 아직 확정되지 않았어요. [행사 종료] 후 보상 유예가 끝나면 확정됩니다.');
    final st = awardsState();
    final steps = st['steps'] as List;
    final last = steps.isNotEmpty ? steps.last as Map : null;
    return jsonResponse({
      'ok': true, 'shown': n, 'total': st['total'],
      'text': last != null ? '${last['band']} ${last['rank']}위 공개' : '공개할 순위가 없어요',
    });
  }));

  app.post('/api/admin/awards/reset', adminRequired((req) {
    db.setSetting('awards_step', 0);
    return jsonResponse({'ok': true});
  }));

  app.get('/admin/print/awards', adminRequired((req) {
    final (snap, fixed) = currentOrLive();
    return htmlResponse(awardsPrintHtml(snap, !fixed));
  }));

  app.get('/admin/print/certificates', adminRequired((req) {
    currentOrLive();
    final live = compute(); // 인증서는 지금 기록(완료 미션·별) 기준
    var rows = (live['all'] as List).cast<Map<String, Object?>>();
    final ids = [for (final x in (req.arg('ids') ?? '').split(',')) if (_digits.hasMatch(x.trim())) x.trim()];
    final band = req.arg('band') ?? '';
    if (ids.isNotEmpty) {
      final want = {for (final x in ids) int.parse(x)};
      rows = [for (final r in rows) if (want.contains(r['id'])) r];
    } else if (truthy(req.arg('names'))) {
      final want = {for (final x in req.arg('names')!.split(',')) if (x.trim().isNotEmpty) x.trim()};
      rows = [for (final r in rows) if (want.contains(r['name'])) r];
    } else if (band.isNotEmpty && band != 'all') {
      final b = (live['bands'] as List).cast<Map>().where((b) => b['key'] == band).firstOrNull;
      rows = b != null ? (b['rows'] as List).cast<Map<String, Object?>>() : [];
    }
    if (req.arg('done_only') == '1') rows = [for (final r in rows) if ((r['done'] as num) > 0) r];
    rows = List.of(rows)
      ..sort((a, b) {
        final c = pyStr(a['grade']).compareTo(pyStr(b['grade']));
        return c != 0 ? c : pyStr(a['name']).compareTo(pyStr(b['name']));
      });
    return htmlResponse(certificatesHtml(rows, live['mission_total']));
  }));

  app.get('/api/admin/final/export.xlsx', adminRequired((req) => shelf.Response.ok(exportXlsx(), headers: {
        'content-type': 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
        'content-disposition': _attach('final_results', '최종결과', 'xlsx'),
      })));

  app.get('/api/admin/final/backup.zip', adminRequired((req) => shelf.Response.ok(backupZip(), headers: {
        'content-type': 'application/zip',
        'content-disposition': _attach('event_result_backup', '행사결과_백업', 'zip'),
      })));
}
