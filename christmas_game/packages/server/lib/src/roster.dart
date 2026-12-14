/// v3.5 명단 사전 등록 · 로그인 카드 · 바로 로그인 QR · 입장 안내 포스터 (Python app/roster.py 전체).
///
/// - 명단 업로드(xlsx/csv) → 미리보기·검증(등록 안 함) → [등록] 시 한 트랜잭션으로 새 학생만 추가(기존 학생 덮어쓰기 없음).
/// - 비밀번호는 회원가입과 똑같이 PBKDF2 해시 + Fernet 암호화(pin_enc) 로 저장. 빈 칸이면 쉬운 번호를 피한 4자리 자동 생성.
/// - 로그인 카드: A4 한 장에 8장. 이름·학년·비밀번호·바로 로그인 QR(/l/<토큰>)·Wi-Fi QR·단계 그림.
///   카드 = 비밀번호와 같으므로 비밀번호가 들어가는 인쇄물·결과 파일은 서버 컴퓨터(localhost) 관리자만 연다.
/// - /l/<토큰>: 설정 login_qr_enabled 가 켜져 있으면 비밀번호 없이 로그인 후 /map. 잘못된 토큰은 항상 같은 안내.
/// - Wi-Fi 비밀번호는 관리자 전용 인쇄물·QR 에만 들어가고 학생 API·페이지에는 절대 넣지 않는다.
/// - Excel 읽기·쓰기는 openpyxl 대신 xlsx.dart, CP949 CSV 는 cp949.dart.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:isolate';

import 'package:cg_core/cg_core.dart';
import 'package:shelf/shelf.dart' as shelf;

import 'clock.dart';
import 'cp949.dart';
import 'db.dart' as db;
import 'helpers.dart';
import 'netinfo.dart' as netinfo;
import 'promo.dart' as promo;
import 'qr_image.dart' as qr_image;
import 'security.dart' as security;
import 'web.dart';
import 'xlsx_io.dart' as xlsx;

const List<String> templateHeaders = ['이름', '학년', '비밀번호(선택)'];
const List<String> resultHeaders = ['이름', '학년', '비밀번호', '결과', '메모'];
const int maxRows = 2000;
const int maxFileBytes = 5 * 1024 * 1024;
final RegExp tokenRe = RegExp(r'^[A-Za-z0-9_\-]{20,64}$');
const int cardsPerPage = 8;
const Set<String> commonPins = {'2580', '0852', '1004', '8282', '1379', '2468', '1357', '9876', '6789'};
const int failWindow = 300;
const int failLimit = 30;
const String _xlsxType = 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet';

/// 등록 결과 파일(메모리, 관리자 전용·짧은 보관) rid → {at, rows}
final Map<String, Map<String, Object?>> _results = {};

/// /l/ 잘못된 토큰 시도 (IP → 시각 목록)
final Map<String, List<double>> fails = {};

/// 비밀번호 암호화 함수(기본 security.encPin). 바꿔 끼울 수 있는 연결점일 뿐 업무 규칙은 같다
/// (테스트 훅이 Python 테스트의 monkeypatch 를 여기에 연결한다).
FutureOr<String> Function(String pin) encPinImpl = security.encPin;

// ---------------------------------------------------------------- 비밀번호·토큰

/// 쉬운 4자리 번호: 같은 숫자 반복, 숫자 2종류뿐, 연속 오름/내림(1234·4321·0123·7890), 흔한 번호.
bool isEasyPin(Object? pin) {
  final s = pyStr(pin);
  if (s.split('').toSet().length <= 2) return true;
  final d = [for (final c in s.split('')) int.parse(c)];
  final steps = {for (var i = 0; i < d.length - 1; i++) (d[i + 1] - d[i]) % 10};
  if (steps.length == 1 && (steps.first == 1 || steps.first == 9)) return true;
  return commonPins.contains(s);
}

String generatePin() {
  while (true) {
    final pin = List.generate(4, (_) => security.choice('0123456789')).join();
    if (!isEasyPin(pin)) return pin;
  }
}

String newToken() => security.tokenUrlsafe(18); // 18바이트 → 24자, 추측 불가

/// 토큰이 없는 학생(현장 가입 등)은 카드 인쇄 시 만든다.
String? ensureToken(Object? studentId, [db.Conn? conn]) {
  final c = conn ?? db.connect();
  final row = c.select1('SELECT login_token FROM students WHERE id=?', [studentId]);
  if (row != null && truthy(row['login_token'])) return row['login_token'] as String;
  final tok = newToken();
  if (conn != null) {
    conn.exec('UPDATE students SET login_token=? WHERE id=? AND login_token IS NULL', [tok, studentId]);
  } else {
    db.tx((x) => x.exec('UPDATE students SET login_token=? WHERE id=? AND login_token IS NULL', [tok, studentId]));
  }
  return c.select1('SELECT login_token FROM students WHERE id=?', [studentId])?['login_token'] as String?;
}

String loginUrl(String token) => '${netinfo.baseUrl()}/l/$token';

// ---------------------------------------------------------------- 명단 파일 읽기·검증

String normalizeGrade(Object? v) {
  final g = pyStr(pyOr(v, '')).replaceAll(RegExp(r'\s|학년|학교'), '');
  return g.replaceAll('초등', '초').replaceAll('중등', '중').replaceAll('고등', '고');
}

String cellText(Object? v) {
  if (v == null) return '';
  if (v is bool) return v ? 'True' : 'False';
  final s = (v is double && v.isFinite && v == v.truncateToDouble()) ? '${v.toInt()}' : pyStr(v);
  return s.replaceAll('　', ' ').trim();
}

class RosterError implements Exception {
  final String message;
  RosterError(this.message);
  @override
  String toString() => message;
}

/// Python csv.reader (기본 방언) 와 같은 규칙으로 나눈다. 빈 줄은 빈 목록.
List<List<String>> csvRows(String text) {
  final rows = <List<String>>[];
  var row = <String>[];
  final field = StringBuffer();
  var inQuotes = false;
  var lineHasData = false;
  void endField() {
    row.add(field.toString());
    field.clear();
  }

  void endLine() {
    if (lineHasData) {
      endField();
      rows.add(row);
    } else {
      rows.add(<String>[]);
    }
    row = <String>[];
    lineHasData = false;
  }

  var i = 0;
  while (i < text.length) {
    final ch = text[i];
    if (inQuotes) {
      if (ch == '"') {
        if (i + 1 < text.length && text[i + 1] == '"') {
          field.write('"');
          i += 2;
          continue;
        }
        inQuotes = false;
      } else {
        field.write(ch);
      }
      i++;
      continue;
    }
    if (ch == '"' && field.isEmpty) {
      inQuotes = true;
      lineHasData = true;
    } else if (ch == ',') {
      lineHasData = true;
      endField();
    } else if (ch == '\r' || ch == '\n') {
      endLine();
      if (ch == '\r' && i + 1 < text.length && text[i + 1] == '\n') i++;
    } else {
      lineHasData = true;
      field.write(ch);
    }
    i++;
  }
  if (lineHasData || inQuotes) endLine();
  return rows;
}

List<List<String>> readTable(List<int> data, String? filename) {
  final name = (filename ?? '').toLowerCase();
  if (data.length > maxFileBytes) throw RosterError('파일이 너무 큽니다(5MB 이하).');
  if (name.endsWith('.xlsx') || (data.length >= 2 && data[0] == 0x50 && data[1] == 0x4B)) {
    try {
      return [for (final r in xlsx.readFirstSheet(data)) [for (final c in r) cellText(c)]];
    } catch (_) {
      throw RosterError('엑셀 파일을 읽을 수 없습니다. 내려받은 양식(.xlsx)에 입력해 주세요.');
    }
  }
  if (name.endsWith('.csv') || name.endsWith('.txt') || name.isEmpty) {
    String? text;
    try {
      var b = data;
      if (b.length >= 3 && b[0] == 0xEF && b[1] == 0xBB && b[2] == 0xBF) b = b.sublist(3); // utf-8-sig
      text = utf8.decode(b);
    } on FormatException {
      try {
        text = decodeCp949(data);
      } on FormatException {
        text = null;
      }
    }
    if (text == null) throw RosterError('CSV 글자 인코딩을 알 수 없습니다(UTF-8 또는 CP949/EUC-KR 로 저장해 주세요).');
    return [for (final r in csvRows(text)) [for (final c in r) cellText(c)]];
  }
  throw RosterError('엑셀(.xlsx) 또는 CSV(.csv) 파일만 올릴 수 있습니다.');
}

/// 머리글(이름·학년·비밀번호)이 있으면 그 순서로, 없으면 1~3열 순서로 읽는다.
List<Map<String, Object?>> tableToRows(List<List<Object?>> table) {
  var t = [for (final r in table) if (r.any((c) => cellText(c).isNotEmpty)) r];
  if (t.isEmpty) return [];
  final col = {'name': 0, 'grade': 1, 'pin': 2};
  final head = [for (final c in t.first) cellText(c).replaceAll(' ', '')];
  if (head.any((h) => h.startsWith('이름'))) {
    for (var i = 0; i < head.length; i++) {
      final h = head[i];
      if (h.startsWith('이름')) {
        col['name'] = i;
      } else if (h.startsWith('학년')) {
        col['grade'] = i;
      } else if (h.startsWith('비밀번호') || h.toUpperCase().startsWith('PIN')) {
        col['pin'] = i;
      }
    }
    t = t.sublist(1);
  }
  if (t.length > maxRows) throw RosterError('한 번에 $maxRows명까지 올릴 수 있습니다.');
  String at(List<Object?> r, int i) => i < r.length ? cellText(r[i]) : '';
  return [for (final r in t) {'name': at(r, col['name']!), 'grade': at(r, col['grade']!), 'pin': at(r, col['pin']!)}];
}

String _noWs(String s) => s.replaceAll(RegExp(r'\s+'), '');

/// 각 줄: status ok | skip(이미 등록) | error. 오류 칸은 errors[필드] 에 이유.
List<Map<String, Object?>> validate(List rows, [Set<Object?>? existing]) {
  existing ??= {for (final r in db.q('SELECT name FROM students')) r['name']};
  final clean = <Map<String, Object?>>[];
  final src = rows.length > maxRows ? rows.sublist(0, maxRows) : rows;
  for (var i = 0; i < src.length; i++) {
    final r = src[i] is Map ? src[i] as Map : const {};
    clean.add({
      'row': i + 1,
      'name': pyLeft(_noWs(cellText(r['name'])), 30),
      'grade': pyLeft(normalizeGrade(cellText(r['grade'])), 10),
      'pin': pyLeft(_noWs(cellText(r['pin'])), 20),
    });
  }
  final counts = <Object?, int>{};
  for (final r in clean) {
    counts[r['name']] = (counts[r['name']] ?? 0) + 1;
  }
  for (final r in clean) {
    final errs = <String, String>{};
    final name = r['name'] as String, grade = r['grade'] as String, pin = r['pin'] as String;
    if (!security.validName(name)) errs['name'] = '이름은 한글 2~10자';
    if (!allGrades.contains(grade)) errs['grade'] = '학년은 초1~초6·중1~중3·고1~고3';
    if (pin.isNotEmpty && !security.validPin(pin)) errs['pin'] = '비밀번호는 숫자 4~8자리(빈 칸이면 자동)';
    if (!errs.containsKey('name') && existing.contains(name)) {
      r.addAll({'status': 'skip', 'errors': <String, String>{}, 'message': '이미 등록된 이름 — 건너뜀'});
      continue;
    }
    if (!errs.containsKey('name') && counts[name]! > 1) errs['name'] = '파일 안에 같은 이름이 여러 번 있어요';
    if (errs.isNotEmpty) {
      r.addAll({'status': 'error', 'errors': errs, 'message': errs.values.join(' / ')});
    } else {
      r.addAll({'status': 'ok', 'errors': <String, String>{}, 'message': '등록 가능${pin.isNotEmpty ? '' : ' (비밀번호 자동)'}'});
    }
  }
  return clean;
}

Map<String, int> summary(List<Map<String, Object?>> rows) =>
    {for (final k in const ['ok', 'skip', 'error']) k: rows.where((r) => r['status'] == k).length};

/// PBKDF2(12만 회)를 isolate 4개에 나눠 계산 (Python 은 스레드 4개).
Future<List<String>> _hashAll(List<String> pins) async {
  if (pins.isEmpty) return [];
  const workers = 4;
  final chunks = <List<String>>[for (var w = 0; w < workers; w++) []];
  for (var i = 0; i < pins.length; i++) {
    chunks[i % workers].add(pins[i]);
  }
  final results = await Future.wait([
    for (final ch in chunks)
      ch.isEmpty ? Future.value(<String>[]) : Isolate.run(() => [for (final p in ch) security.hashSecret(p)])
  ]);
  return [for (var i = 0; i < pins.length; i++) results[i % workers][i ~/ workers]];
}

/// 검증을 다시 하고, ok 줄만 한 트랜잭션으로 추가. 비밀번호 해시·암호화는 잠금 밖에서 미리 계산한다
/// (암호화 중 오류가 나면 아무도 등록되지 않는다 — Python 판의 트랜잭션 롤백과 같은 결과).
Future<List<Map<String, Object?>>> registerRows(List rows) async {
  final checked = validate(rows);
  final todo = [for (final r in checked) if (r['status'] == 'ok') r];
  for (final r in todo) {
    if ((r['pin'] as String).isEmpty) {
      r['pin'] = generatePin();
      r['auto_pin'] = true;
    }
  }
  final pins = [for (final r in todo) r['pin'] as String];
  final hashes = await _hashAll(pins);
  final encs = <String>[];
  for (final p in pins) {
    encs.add(await encPinImpl(p));
  }
  final t = now();
  db.tx((c) {
    final existing = {for (final x in c.select('SELECT name FROM students')) x['name']};
    var n = 0;
    for (var i = 0; i < todo.length; i++) {
      final r = todo[i];
      if (existing.contains(r['name'])) {
        // 미리보기 이후 누군가 가입한 경우: 덮어쓰지 않고 건너뜀
        r.addAll({'status': 'skip', 'message': '이미 등록된 이름 — 건너뜀'});
        continue;
      }
      c.exec('INSERT INTO students(name,grade,pin_hash,pin_enc,created_at,login_token) VALUES(?,?,?,?,?,?)',
          [r['name'], r['grade'], hashes[i], encs[i], t, newToken()]);
      existing.add(r['name']);
      r.addAll({'status': 'registered', 'message': '등록 완료${r['auto_pin'] == true ? ' (비밀번호 자동 생성)' : ''}'});
      n++;
    }
    db.logAdmin('roster_import', 'registered=$n', c);
  });
  for (final r in checked) {
    if (r['status'] != 'registered') r['pin'] = ''; // 등록하지 않은 줄의 비밀번호는 결과 파일에 남기지 않는다
  }
  final ids = {for (final x in db.q('SELECT id,name FROM students')) x['name']: x['id']};
  for (final r in checked) {
    if (r['status'] == 'registered') r['id'] = ids[r['name']];
  }
  return checked;
}

const Map<String, String> statusLabel = {'registered': '등록', 'skip': '건너뜀', 'error': '오류', 'ok': '등록 가능'};

String storeResult(List<Map<String, Object?>> rows) {
  final rid = security.tokenUrlsafe(12);
  final t = now();
  _results.removeWhere((k, v) => t - (v['at'] as double) > 3600);
  while (_results.length >= 20) {
    final oldest = _results.entries.reduce((a, b) => (a.value['at'] as double) <= (b.value['at'] as double) ? a : b).key;
    _results.remove(oldest);
  }
  _results[rid] = {'at': t, 'rows': rows};
  return rid;
}

List<Map<String, Object?>>? resultRows(String rid) => _results[rid]?['rows'] as List<Map<String, Object?>>?;

List<int> xlsxBytes(List<String> headers, List<List<Object?>> rows, {List<int> textCols = const []}) {
  const w = [14, 8, 14, 10, 34];
  return xlsx.styledXlsxBytes('명단', headers, rows,
      headerFill: 'FFE0E0',
      widths: w.sublist(0, headers.length < w.length ? headers.length : w.length),
      textCols: textCols,
      textRows: 300);
}

String _csvRow(List<Object?> cells) {
  String cell(Object? v) {
    final s = v == null ? '' : pyStr(v);
    if (s.contains(',') || s.contains('"') || s.contains('\n') || s.contains('\r')) return '"${s.replaceAll('"', '""')}"';
    return s;
  }

  return '${cells.map(cell).join(',')}\r\n';
}

List<int> csvBytes(List<String> headers, List<List<Object?>> rows) {
  final sb = StringBuffer('﻿')..write(_csvRow(headers));
  for (final r in rows) {
    sb.write(_csvRow(r));
  }
  return utf8.encode(sb.toString());
}

// ---------------------------------------------------------------- QR·인쇄 도우미

/// Wi-Fi 자동 연결 QR 문자열. SSID 가 없으면 null.
String? wifiQrText() {
  String esc(String v) => v.split('').map((ch) => r'\;,:"'.contains(ch) ? '\\$ch' : ch).join();
  final ssid = pyStr(pyOr(db.getSetting('wifi_ssid', ''), ''));
  if (ssid.isEmpty) return null;
  final sec = pyStr(pyOr(db.getSetting('wifi_security', 'WPA'), 'WPA'));
  final pw = pyStr(pyOr(db.getSetting('wifi_password', ''), ''));
  var txt = 'WIFI:T:$sec;S:${esc(ssid)};';
  if (sec != 'nopass') txt += 'P:${esc(pw)};';
  if (truthy(db.getSetting('wifi_hidden', false))) txt += 'H:true;';
  return '$txt;';
}

String qrDataUri(String text, {int box = 8, int border = 4}) =>
    qr_image.qrDataUri(text, boxSize: box, border: border);

String joinUrl() {
  final t = db.q1("SELECT * FROM tags WHERE code='JOIN'");
  return t != null ? netinfo.tagUrl(t) : '${netinfo.baseUrl()}/t/JOIN';
}

/// 인쇄용 협찬·홍보 줄 (print_card 슬롯 설정을 따름). QR 안에는 로고를 넣지 않는다.
String promoStripHtml() {
  final e = htmlEscape;
  final slot = promo.resolveSlots(['print_card'], variant: 'p', countStats: true)['print_card'] as Map;
  if (slot['mode'] == 'hidden') return '';
  final parts = <String>[];
  for (final it in (slot['items'] as List? ?? const [])) {
    final m = it as Map;
    var inner = '';
    if (truthy(m['logo'])) inner += '<img src="${e(pyStr(m['logo']))}" alt="${e(pyStr(pyOr(m['alt'], '')))}">';
    if (truthy(m['show_name']) && truthy(m['name'])) inner += '<span class="pn">${e(pyStr(m['name']))}</span>';
    if (truthy(m['text'])) inner += '<span class="pt">${e(pyStr(m['text']))}</span>';
    parts.add('<div class="pi">$inner</div>');
  }
  final label = slot['mode'] == 'sponsors' ? '<span class="pl">협찬</span>' : '';
  return '<div class="promo">$label${parts.join()}</div>';
}

const printCssBase = """body { font-family:'Malgun Gothic','Apple SD Gothic Neo',sans-serif; margin:0; color:#222; }
.bar { padding:10px; background:#eee; font-size:14px; } @media print { .bar { display:none; } }
.promo { display:flex; gap:3mm; justify-content:center; align-items:center; flex-wrap:nowrap; overflow:hidden; }
.pl { font-size:6.5pt; color:#999; border:1px solid #ccc; border-radius:3px; padding:0 1mm; }
.pi { display:flex; align-items:center; gap:1.5mm; max-width:40mm; overflow:hidden; }
.pi img { object-fit:contain; } .pn { font-weight:bold; font-size:8pt; } .pt { font-size:7pt; color:#555; white-space:nowrap; overflow:hidden; text-overflow:ellipsis; }
.qr { image-rendering:pixelated; background:#fff; display:block; margin:0 auto; }""";

/// 입장 안내 포스터(A4): ① Wi-Fi QR ② 게임 시작 QR 또는 NFC ③ '인터넷 없음' 알림이 나와도 연결 유지.
String entrancePosterHtml() {
  final e = htmlEscape;
  final ssid = pyStr(pyOr(db.getSetting('wifi_ssid', ''), ''));
  final pw = pyStr(pyOr(db.getSetting('wifi_password', ''), ''));
  final sec = db.getSetting('wifi_security', 'WPA');
  final ev = promo.eventInfo('p');
  final wtxt = wifiQrText();
  final signupOn = truthy(db.getSetting('allow_signup', true));
  final wifiUri = wtxt != null ? qrDataUri(wtxt) : null;
  final promoHtml = promoStripHtml();
  final String step2;
  if (signupOn) {
    step2 = '<img class="qr" src="${qrDataUri(joinUrl())}" alt="게임 시작 QR">'
        '<div class="big">게임 시작 QR 찍기</div><div class="sm">또는 회원가입 NFC 카드에 휴대폰 뒷면 대기 📱〰️</div>';
  } else {
    step2 = '<div class="pict">🪪📱</div><div class="big">로그인 카드의 ② 로그인 QR 찍기</div>'
        '<div class="sm">로그인 카드는 선생님께 받아요</div>';
  }
  final wifiBlock = wifiUri != null
      ? '<img class="qr" src="$wifiUri" alt="Wi-Fi QR"><div class="big">카메라로 Wi-Fi QR 찍기</div>'
          '<div class="sm">"네트워크 연결" 알림을 누르면 자동 연결</div>'
      : '<div class="pict">📶</div><div class="big">학원 Wi-Fi 연결</div>';
  const css = '$printCssBase\n'
      '@page { size: A4; margin: 10mm; }\n'
      '.poster { border:4px solid #c62828; border-radius:16px; padding:7mm 8mm; text-align:center; box-sizing:border-box; }\n'
      'h1 { font-size:26pt; margin:1mm 0 3mm; } .ev { color:#c62828; font-weight:bold; font-size:14pt; }\n'
      '.warn { background:#fff3cc; border-radius:10px; padding:3mm; font-size:12.5pt; font-weight:bold; }\n'
      '.steps { display:grid; grid-template-columns: 1fr 1fr 1fr; gap:5mm; margin:5mm 0; align-items:stretch; }\n'
      '.step { border:2px solid #ddd; border-radius:12px; padding:4mm 3mm; display:flex; flex-direction:column; align-items:center; gap:2mm; }\n'
      '.num { width:13mm; height:13mm; border-radius:50%; background:#c62828; color:#fff; font-size:20pt; font-weight:bold; line-height:13mm; }\n'
      '.step .qr { width:46mm; height:46mm; } .big { font-size:14pt; font-weight:bold; } .sm { font-size:10.5pt; color:#444; }\n'
      '.pict { font-size:40pt; line-height:46mm; height:46mm; }\n'
      '.phone { width:44mm; border:3px solid #333; border-radius:6mm; padding:3mm 2mm; background:#f7f7f7; text-align:left; font-size:9pt; }\n'
      '.noti { background:#fff; border-radius:2mm; padding:2mm; box-shadow:0 0 0 1px #ccc; } .noti .t { font-weight:bold; }\n'
      '.keepbtn { display:inline-block; margin-top:2mm; background:#1a7f37; color:#fff; border-radius:2mm; padding:1mm 3mm; font-weight:bold; }\n'
      '.ssid { font-size:16pt; font-weight:bold; margin:3mm 0; }\n'
      '.tips { text-align:left; font-size:10.5pt; line-height:1.55; margin:3mm auto 0; max-width:175mm; }\n'
      '.promo { margin-top:4mm; height:16mm; } .pi img { max-height:12mm; max-width:40mm; }';
  final pwLine = (sec != 'nopass' && pw.isNotEmpty) ? '<br>비밀번호: ${e(pw)}' : '';
  return '''<!doctype html><html lang="ko"><head><meta charset="utf-8"><title>입장 안내 포스터</title><style>$css</style></head><body>
<div class="bar"><button onclick="print()">인쇄하기</button> · 입장 안내 포스터(A4) — 입구·회원가입 카드 옆·교실에 붙여 주세요.</div>
<div class="poster"><div class="ev">${e(pyStr(pyOr(ev['event_name'], '')))}</div>
<h1>🎄 이렇게 시작해요!</h1>
<div class="warn">모바일 데이터(LTE·5G)로는 미션 게임이 열리지 않아요. 꼭 학원 Wi-Fi 에 연결해 주세요.</div>
<div class="steps">
 <div class="step s1"><div class="num">1</div>$wifiBlock</div>
 <div class="step s2"><div class="num">2</div>$step2</div>
 <div class="step s3"><div class="num">3</div>
  <div class="phone"><div class="noti"><div class="t">⚠️ 인터넷에 연결되어 있지 않음</div><div>이 Wi-Fi 를 계속 사용할까요?</div>
  <span class="keepbtn">✔ 연결 유지</span></div></div>
  <div class="big">"인터넷 없음" 알림이 나와도 연결 유지</div><div class="sm">학원 Wi-Fi 는 인터넷 없이 게임만 돼요. 정상이에요!</div></div>
</div>
<div class="ssid">📶 Wi-Fi 이름: ${e(ssid)}$pwLine</div>
<div class="tips"><b>📱 연결이 자꾸 끊기거나 게임이 안 열리면</b><br>
· <b>삼성</b>: 설정 → 연결 → Wi-Fi → (⋮) 인텔리전트 Wi-Fi → <b>"모바일 데이터로 전환" 끄기</b> (또는 잠시 모바일 데이터 끄기)<br>
· <b>아이폰</b>: 설정 → 셀룰러 → 맨 아래 <b>"Wi-Fi 지원" 끄기</b> (또는 잠시 셀룰러 데이터 끄기)<br>
· 그래도 안 되면 선생님께 말씀해 주세요!</div>
$promoHtml</div></body></html>''';
}

String loginCardsHtml(List<db.Row> students) {
  final e = htmlEscape;
  final ev = promo.eventInfo('p');
  final wtxt = wifiQrText();
  final wifiUri = wtxt != null ? qrDataUri(wtxt, box: 6, border: 3) : null;
  final ssid = pyStr(pyOr(db.getSetting('wifi_ssid', ''), ''));
  final promoHtml = promoStripHtml();
  final qrOff = !truthy(db.getSetting('login_qr_enabled', true));
  final cards = <String>[];
  for (final s in students) {
    final pin = pyStr(pyOr(security.decPin(s['pin_enc'] as String?), '(선생님께 문의)'));
    final loginUri = qrDataUri(loginUrl(s['login_token'] as String), box: 6, border: 3);
    final wifiBox = wifiUri != null
        ? '<div class="qb"><img class="qr wifi-qr" src="$wifiUri" alt="Wi-Fi QR"><b>① Wi-Fi</b><span class="ss">${e(ssid)}</span></div>'
        : '';
    final steps = wifiUri != null
        ? '<div class="steps"><span>📶 1. Wi-Fi QR 찍기</span><span class="ar">→</span><span>🔑 2. 로그인 QR 찍기</span></div>'
        : '<div class="steps"><span>📶 학원 Wi-Fi 연결 후</span><span class="ar">→</span><span>🔑 로그인 QR 찍기</span></div>';
    final offNote = qrOff ? '<span class="ss">(지금은 이름·비밀번호로 로그인)</span>' : '';
    cards.add('<div class="lc" data-student="${pyInt(s['id'])}">\n'
        ' <div class="ev">${e(pyStr(pyOr(ev['event_name'], '')))}</div>\n'
        ' <div class="who"><span class="nm">${e(pyStr(s['name']))}</span><span class="gr">${e(pyStr(s['grade']))}</span></div>\n'
        ' <div class="pw">비밀번호 <b>${e(pin)}</b></div>\n'
        ' <div class="qrs">$wifiBox<div class="qb"><img class="qr login-qr" src="$loginUri" alt="로그인 QR">'
        '<b>${wifiUri != null ? '② ' : ''}로그인</b>$offNote</div></div>\n'
        ' $steps\n'
        ' <div class="keep">🔒 이 카드는 비밀번호와 같아요. 다른 사람에게 보여 주거나 빌려주지 마세요.</div>\n'
        ' $promoHtml\n'
        '</div>');
  }
  final pages = <String>[];
  for (var i = 0; i < cards.length; i += cardsPerPage) {
    final end = i + cardsPerPage > cards.length ? cards.length : i + cardsPerPage;
    pages.add('<section class="page">${cards.sublist(i, end).join()}</section>');
  }
  const css = '$printCssBase\n'
      '@page { size: A4; margin: 7mm; }\n'
      '.page { display:grid; grid-template-columns: 1fr 1fr; grid-template-rows: repeat(4, 69mm); gap:2mm; width:196mm; break-after:page; page-break-after:always; }\n'
      '.page:last-child { break-after:auto; page-break-after:auto; }\n'
      '.lc { border:1.5px dashed #b22; border-radius:4mm; padding:2.5mm 3mm; box-sizing:border-box; overflow:hidden; display:flex; flex-direction:column; gap:1mm; break-inside:avoid; }\n'
      '.ev { font-size:8pt; color:#b22; font-weight:bold; text-align:center; white-space:nowrap; overflow:hidden; text-overflow:ellipsis; min-height:1em; }\n'
      '.who { display:flex; align-items:baseline; justify-content:center; gap:3mm; } .nm { font-size:17pt; font-weight:bold; } .gr { font-size:11pt; }\n'
      '.pw { text-align:center; font-size:10pt; } .pw b { font-size:14pt; letter-spacing:2px; font-family:Consolas,monospace; }\n'
      '.qrs { display:flex; justify-content:center; gap:6mm; } .qb { text-align:center; font-size:8pt; display:flex; flex-direction:column; align-items:center; }\n'
      '.qb .qr { width:26mm; height:26mm; } .ss { font-size:6.5pt; color:#555; max-width:30mm; overflow:hidden; white-space:nowrap; text-overflow:ellipsis; }\n'
      '.steps { display:flex; justify-content:center; align-items:center; gap:2mm; font-size:8.5pt; font-weight:bold; } .steps span { background:#eef8f0; border-radius:2mm; padding:0.5mm 1.5mm; } .steps .ar { background:none; }\n'
      '.keep { font-size:6.5pt; color:#777; text-align:center; }\n'
      '.promo { height:7mm; } .pi img { max-height:6mm; max-width:24mm; }';
  final body = pages.isNotEmpty ? pages.join() : "<p style='padding:20px'>인쇄할 학생이 없습니다.</p>";
  return '<!doctype html><html lang="ko"><head><meta charset="utf-8"><title>로그인 카드 인쇄</title><style>$css</style></head><body>\n'
      '<div class="bar"><button onclick="print()">인쇄하기</button> · A4 한 장에 $cardsPerPage명 · 총 ${students.length}명 ·\n'
      ' <b>이 카드는 비밀번호와 같습니다. 학생에게 직접 나눠 주고, 남은 카드는 회수·폐기하세요.</b> 잃어버리면 [로그인 카드 다시 발급]으로 예전 카드를 무효로 하세요.</div>\n'
      '$body</body></html>';
}

// ---------------------------------------------------------------- 라우트

/// /l/ 잘못된 토큰 시도 수(최근 5분). [add] 면 지금 시도를 더한다.
int failCount(String ip, {bool add = false}) {
  final t = now();
  final lst = [for (final x in fails[ip] ?? const <double>[]) if (t - x < failWindow) x];
  if (add) lst.add(t);
  if (lst.isNotEmpty) {
    fails[ip] = lst;
  } else {
    fails.remove(ip);
  }
  if (fails.length > 5000) fails.clear();
  return lst.length;
}

const String _localOnlyMsg = '비밀번호·로그인 QR 이 들어간 카드와 결과 파일은 보안을 위해 서버 컴퓨터(localhost)에서만 열 수 있습니다. '
    '(학원 Wi-Fi 의 HTTP 통신은 암호화되지 않습니다)';

shelf.Response _download(List<int> bytes, String mimetype, String filename, {Map<String, Object> extra = const {}}) =>
    shelf.Response.ok(bytes, headers: {
      'content-type': mimetype,
      'content-disposition': 'attachment; filename=$filename',
      ...extra,
    });

void registerRoster(App app) {
  // ---- 학생: 바로 로그인 QR
  app.get('/l/<token>', (req) {
    final token = req.params['token']!;
    if (!truthy(db.getSetting('login_qr_enabled', true))) {
      return messagePage('로그인 QR 을 지금은 쓸 수 없어요', '선생님이 로그인 QR 을 꺼 두었어요. 카드에 적힌 이름과 비밀번호로 로그인해 주세요.',
          link: '/login', linkText: '이름·비밀번호로 로그인');
    }
    final ip = req.remoteAddr;
    if (failCount(ip) >= failLimit) {
      return messagePage('잠시 후 다시 시도해 주세요', '잘못된 로그인 QR 을 너무 많이 열었어요. 선생님께 말씀해 주세요.',
          link: '/login', linkText: '이름·비밀번호로 로그인', status: 429);
    }
    final st = tokenRe.hasMatch(token) ? db.q1('SELECT * FROM students WHERE login_token=?', [token]) : null;
    if (st == null || st.t('disabled')) {
      failCount(ip, add: true);
      return messagePage('로그인 카드를 확인할 수 없어요', '카드가 다시 발급되었거나 올바르지 않은 QR 이에요. 선생님께 새 로그인 카드를 받아 주세요.',
          link: '/login', linkText: '이름·비밀번호로 로그인', status: 404);
    }
    db.tx((c) => c.exec('UPDATE students SET fail_count=0, last_seen=? WHERE id=?', [now(), st['id']]));
    req.session.pop('sid');
    req.session.permanent = true;
    req.session['sid'] = st['id'];
    req.session['sv'] = st['session_ver'];
    return redirect('/map').change(headers: {'cache-control': 'no-store'});
  });

  // ---- 관리자: 명단 양식·미리보기·등록
  app.get('/api/admin/roster/template.<fmt>', adminRequired((req) {
    const sample = [
      ['김산타', '초3', ''],
      ['이루돌', '중1', '5823'],
    ];
    final fmt = req.params['fmt'];
    if (fmt == 'xlsx') {
      return _download(xlsxBytes(templateHeaders, sample, textCols: const [2]), _xlsxType, 'student_roster_template.xlsx',
          extra: cacheHeaders(0));
    }
    if (fmt == 'csv') return _download(csvBytes(templateHeaders, sample), 'text/csv; charset=utf-8', 'student_roster_template.csv');
    return err('양식 형식은 xlsx 또는 csv 입니다.', 404);
  }));

  app.post('/api/admin/roster/preview', adminRequired((req) {
    final f = req.files['file'];
    if (f == null) return err('파일을 선택해 주세요.');
    final data = f.bytes.length > maxFileBytes + 1 ? f.bytes.sublist(0, maxFileBytes + 1) : f.bytes;
    final List<Map<String, Object?>> rows;
    try {
      rows = tableToRows(readTable(data, f.filename));
    } on RosterError catch (e) {
      return err(e.message);
    }
    if (rows.isEmpty) return err('파일에 학생이 없습니다. 양식의 이름·학년 칸을 채워 주세요.');
    final checked = validate(rows);
    return ok({'rows': checked, 'summary': summary(checked)});
  }));

  app.post('/api/admin/roster/validate', adminRequired((req) {
    final rows = req.body()['rows'];
    if (rows is! List || rows.isEmpty) return err('검사할 명단이 없습니다.');
    if (rows.length > maxRows) return err('한 번에 $maxRows명까지 올릴 수 있습니다.');
    final checked = validate(rows);
    return ok({'rows': checked, 'summary': summary(checked)});
  }));

  app.post('/api/admin/roster/register', adminRequired((req) async {
    final rows = req.body()['rows'];
    if (rows is! List || rows.isEmpty) return err('등록할 명단이 없습니다.');
    if (rows.length > maxRows) return err('한 번에 $maxRows명까지 올릴 수 있습니다.');
    final out = await registerRows(rows);
    final rid = storeResult(out);
    final counts = {
      'registered': out.where((r) => r['status'] == 'registered').length,
      'skipped': out.where((r) => r['status'] == 'skip').length,
      'errors': out.where((r) => r['status'] == 'error').length,
    };
    // 비밀번호는 응답에 넣지 않음
    final public = [
      for (final r in out) {for (final k in const ['row', 'name', 'grade', 'status', 'message', 'id']) k: r[k]}
    ];
    return ok({
      'result_id': rid, 'counts': counts, 'rows': public, 'can_download': remoteIsLocal(req),
      'message': '등록 ${counts['registered']}명 / 건너뜀 ${counts['skipped']}명 / 오류 ${counts['errors']}명',
    });
  }));

  app.get('/api/admin/roster/result/<rid>.<fmt>', adminRequired((req) {
    if (!remoteIsLocal(req)) return err(_localOnlyMsg, 403);
    final rid = req.params['rid']!;
    final rows = resultRows(rid);
    if (rows == null) return err('결과 파일이 만료되었습니다(1시간 보관). 학생 비밀번호는 학생 관리에서 확인하세요.', 404);
    final data = [
      for (final r in rows) [r['name'], r['grade'], pyOr(r['pin'], ''), statusLabel[r['status']] ?? r['status'], r['message'] ?? '']
    ];
    db.logAdmin('roster_result_download', rid);
    final fmt = req.params['fmt'];
    if (fmt == 'xlsx') {
      return _download(xlsxBytes(resultHeaders, data, textCols: const [2]), _xlsxType, 'student_roster_result.xlsx',
          extra: cacheHeaders(0));
    }
    if (fmt == 'csv') {
      return _download(csvBytes(resultHeaders, data), 'text/csv; charset=utf-8', 'student_roster_result.csv',
          extra: const {'cache-control': 'no-store'});
    }
    return err('형식은 xlsx 또는 csv 입니다.', 404);
  }));

  // ---- 관리자: 로그인 카드
  app.post('/api/admin/students/<int:sid>/login_card/reissue', adminRequired((req) {
    final sid = int.parse(req.params['sid']!);
    final s = db.q1('SELECT id, name FROM students WHERE id=?', [sid]);
    if (s == null) return err('학생을 찾을 수 없습니다.', 404);
    db.tx((c) {
      // 새 토큰 + 이전 카드로 로그인된 기기도 로그아웃
      c.exec('UPDATE students SET login_token=?, session_ver=session_ver+1 WHERE id=?', [newToken(), sid]);
      db.logAdmin('login_card_reissue', '$sid:${s['name']}', c);
    });
    return ok({
      'message': "'${s['name']}' 학생의 로그인 카드를 다시 발급했습니다. 예전 카드의 로그인 QR 은 더 이상 쓸 수 없고, "
          '이 학생은 모든 기기에서 로그아웃됩니다. 새 카드를 인쇄해 주세요.',
    });
  }));

  app.get('/admin/print/login_cards', (req) {
    if (!isAdmin(req)) return redirect('/admin');
    if (!remoteIsLocal(req)) {
      return htmlResponse("<meta charset=utf-8><p style='font:16px sans-serif;padding:20px'>${htmlEscape(_localOnlyMsg)}</p>",
          status: 403);
    }
    final raw = req.arg('ids') ?? '';
    List<int> ids;
    if (raw == 'all' || req.arg('all') == '1') {
      ids = [for (final r in db.q('SELECT id FROM students WHERE disabled=0 ORDER BY grade, name')) r.i('id')];
    } else {
      ids = [for (final x in raw.split(',')) if (pyIsDigit(x.trim())) int.parse(x.trim())].take(2000).toList();
    }
    db.tx((c) {
      for (final i in ids) {
        ensureToken(i, c);
      }
    });
    var students = <db.Row>[];
    if (ids.isNotEmpty) {
      final got = {
        for (final r in db.q('SELECT * FROM students WHERE id IN (${List.filled(ids.length, '?').join(',')})', ids)) r['id']: r
      };
      students = [for (final i in ids) if (got.containsKey(i)) got[i]!];
    }
    db.logAdmin('print_login_cards', '${students.length}');
    return htmlResponse(loginCardsHtml(students), headers: {'cache-control': 'no-store'});
  });

  app.get('/api/admin/roster/status', adminRequired((req) => ok({
        'login_qr_enabled': truthy(db.getSetting('login_qr_enabled', true)),
        'allow_signup': truthy(db.getSetting('allow_signup', true)),
        'can_print_cards': remoteIsLocal(req),
        'has_wifi': truthy(wifiQrText()),
      })));
}
