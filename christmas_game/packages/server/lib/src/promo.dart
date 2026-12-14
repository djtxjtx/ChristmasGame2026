/// 협찬·홍보 콘텐츠 관리 (Python app/promo.py 전체).
///
/// - 협찬사 0개가 정상 기본 상태. 이름·로고·문구는 모두 DB + 데이터 폴더 uploads/promo (코드에 없음).
/// - 로고는 PNG/JPG/WebP 만(SVG 거부), 5MB 제한. 원본 + 슬롯용(_s)/인쇄용(_p) WebP 변환본.
/// - 파일 이름 = 내용 해시 → 로고를 바꾸면 주소가 바뀐다(캐시 문제 없음).
/// - 통계는 슬롯·협찬사별 집계 수치만 저장.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:cg_core/cg_core.dart';
import 'package:crypto/crypto.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;

import 'clock.dart';
import 'config.dart';
import 'db.dart' as db;

const Map<String, int> limits = {
  'name': 30, 'memo': 300, 'alt_text': 40, 'short_text': 40, 'long_text': 200, 'website': 200,
  'event_name': 40, 'host_text': 60, 'organizer_text': 80, 'academy_name': 30, 'academy_text': 60,
  'recruit_text': 40, 'celebrate_text': 40, 'tier': 20,
};
const Map<String, String> defaultModes = {
  'hidden': '홍보 영역 숨김', 'academy': '학원 자체 홍보 표시',
  'recruit': '협찬사 모집 안내 문구 표시', 'celebrate': '행사 축하 문구 표시',
};
const List<String> promoSettingKeys = [
  'promo_default_mode', 'promo_global_off', 'promo_stats_enabled', 'promo_links_enabled',
  'event_name', 'host_text', 'host_logo_key', 'organizer_text', 'organizer_logo_key',
  'academy_name', 'academy_text', 'academy_logo_key', 'recruit_text', 'celebrate_text',
];
const Map<img.ImageFormat, String> allowedFormats = {img.ImageFormat.png: 'png', img.ImageFormat.jpg: 'jpg', img.ImageFormat.webp: 'webp'};

/// s: 화면 슬롯용(2배 해상도), p: 인쇄용
const Map<String, (int, int)> variants = {'s': (480, 192), 'p': (1200, 480)};

String promoDir() {
  final d = p.join(dataDir(), 'uploads', 'promo');
  Directory(d).createSync(recursive: true);
  return d;
}

/// 일반 텍스트로만 저장. 줄바꿈·제어문자 정리 및 길이 제한.
String cleanText(Object? value, String key) {
  if (value == null) return '';
  var s = pyStr(value).replaceAll('\r', '');
  if (key != 'long_text' && key != 'memo') s = s.replaceAll('\n', ' ');
  s = String.fromCharCodes(s.runes.where((r) => r == 10 || r >= 0x20));
  return pyLeft(s.trim(), limits[key] ?? 200);
}

class UploadError implements Exception {
  final String message;
  UploadError(this.message);
  @override
  String toString() => message;
}

bool _startsWith(List<int> b, String s) {
  final u = ascii.encode(s);
  if (b.length < u.length) return false;
  for (var i = 0; i < u.length; i++) {
    if (b[i] != u[i]) return false;
  }
  return true;
}

bool _contains(List<int> b, String s) {
  final u = ascii.encode(s);
  outer:
  for (var i = 0; i + u.length <= b.length; i++) {
    for (var j = 0; j < u.length; j++) {
      if (b[i + j] != u[j]) continue outer;
    }
    return true;
  }
  return false;
}

/// PIL Image.thumbnail 의 크기 계산 (비율 유지, 늘리지 않음). 줄일 필요 없으면 null.
(int, int)? thumbnailSize(int w, int h, (int, int) box) {
  var (x, y) = box;
  if (x >= w && y >= h) return null;
  final aspect = w / h;
  int roundAspect(double number, double Function(int n) key) {
    final f = number.floor(), c = number.ceil();
    final v = key(f) <= key(c) ? f : c;
    return v > 1 ? v : 1;
  }

  if (x / y >= aspect) {
    final yy = y;
    x = roundAspect(yy * aspect, (n) => (aspect - n / yy).abs());
  } else {
    final xx = x;
    y = roundAspect(xx / aspect, (n) => n == 0 ? 0 : (aspect - xx / n).abs());
  }
  return (x, y);
}

/// 이미지 검증·저장 → (key, 너비, 높이)
(String, int, int) processImage(List<int> data, {String filename = '', String? folder, Map<String, (int, int)> variants = variants}) {
  if (data.length > maxUploadBytes) throw UploadError('파일이 너무 큽니다. 5MB 이하 파일만 올릴 수 있습니다.');
  if (data.isEmpty) throw UploadError('빈 파일입니다.');
  // head = data[:512].lstrip().lower()
  var start = 0;
  final end = data.length < 512 ? data.length : 512;
  while (start < end && const [0x20, 0x09, 0x0a, 0x0d, 0x0b, 0x0c].contains(data[start])) {
    start++;
  }
  final head = [for (final b in data.sublist(start, end)) (b >= 0x41 && b <= 0x5a) ? b + 32 : b];
  final fl = filename.toLowerCase();
  if (fl.endsWith('.svg') || fl.endsWith('.svgz') || _startsWith(head, '<svg') || _startsWith(head, '<?xml') || _contains(head, '<svg')) {
    throw UploadError('SVG 파일은 보안상 올릴 수 없습니다. PNG, JPG, WebP 파일을 사용해 주세요.');
  }
  final bytes = data is Uint8List ? data : Uint8List.fromList(data);
  final fmt = img.findFormatForData(bytes);
  img.Image? im;
  try {
    final dec = img.findDecoderForData(bytes);
    im = dec?.decode(bytes, frame: 0);
  } catch (_) {
    im = null;
  }
  if (im == null) throw UploadError('이미지 파일을 읽을 수 없습니다. PNG, JPG, WebP 파일만 올릴 수 있습니다.');
  if (!allowedFormats.containsKey(fmt)) throw UploadError('PNG, JPG, WebP 형식만 올릴 수 있습니다.');
  if (im.width * im.height > 40000000) throw UploadError('이미지 해상도가 너무 큽니다.');
  folder ??= promoDir();
  final key = sha256.convert(bytes).toString().substring(0, 20);
  final orig = File(p.join(folder, '${key}_orig.${allowedFormats[fmt]}'));
  if (!orig.existsSync()) orig.writeAsBytesSync(bytes);
  var base = im;
  if (base.hasPalette) base = base.convert(numChannels: base.palette!.numChannels);
  if (base.format != img.Format.uint8) base = base.convert(format: img.Format.uint8);
  if (base.numChannels < 3) base = base.convert(numChannels: base.numChannels == 2 ? 4 : 3);
  for (final e in variants.entries) {
    final out = File(p.join(folder, '${key}_${e.key}.webp'));
    if (out.existsSync()) continue;
    final size = thumbnailSize(base.width, base.height, e.value);
    final v = size == null ? base : img.copyResize(base, width: size.$1, height: size.$2, interpolation: img.Interpolation.cubic);
    out.writeAsBytesSync(img.WebPEncoder(lossless: false, quality: 88, method: 4).encode(v));
  }
  return (key, im.width, im.height);
}

String? logoUrl(Object? key, [String variant = 's']) {
  if (key is! String || key.isEmpty) return null;
  if (!File(p.join(promoDir(), '${key}_$variant.webp')).existsSync()) return null;
  return '/media/promo/${key}_$variant.webp?v=${key.length > 8 ? key.substring(0, 8) : key}';
}

List<String> logoFiles(Object? key) {
  if (key is! String || key.isEmpty) return const [];
  return [
    for (final f in Directory(promoDir()).listSync())
      if (p.basename(f.path).startsWith('${key}_')) p.basename(f.path)
  ];
}

// ---------------- 표시 해석 ----------------

bool visibleNow(Object sp, num now) {
  Object? g(String k) => sp is db.Row ? sp[k] : (sp as Map)[k];
  if (!truthy(g('active')) || truthy(g('archived'))) return false;
  final s = g('start_at'), e = g('end_at');
  if (truthy(s) && now < (s as num)) return false;
  if (truthy(e) && now > (e as num)) return false;
  return true;
}

List<db.Row> visibleSponsors([double? t]) {
  final n = (t == null || t == 0) ? now() : t;
  final rows = db.q('SELECT s.*, t.name AS tier_name, COALESCE(t.sort_order, 999) AS tier_order FROM sponsors s '
      'LEFT JOIN sponsor_tiers t ON t.id=s.tier_id ORDER BY tier_order, s.sort_order, s.id');
  return [for (final r in rows) if (visibleNow(r, n)) r];
}

String _s(Map st, String k) => pyStr(pyOr(st[k], ''));

List<Map<String, Object?>> _fallbackItems(Object? mode, Map st, String variant) {
  if (mode == 'academy') {
    final name = _s(st, 'academy_name'), text = _s(st, 'academy_text');
    final logo = logoUrl(st['academy_logo_key'], variant);
    if (name.isEmpty && text.isEmpty && logo == null) return [];
    return [
      {'id': 0, 'name': name, 'show_name': name.isNotEmpty, 'text': text, 'logo': logo, 'alt': name}
    ];
  }
  if (mode == 'recruit') {
    final t = _s(st, 'recruit_text');
    return t.isNotEmpty
        ? [
            {'id': 0, 'name': '', 'show_name': false, 'text': t, 'logo': null, 'alt': ''}
          ]
        : [];
  }
  if (mode == 'celebrate') {
    final t = _s(st, 'celebrate_text'), name = _s(st, 'event_name');
    if (t.isEmpty && name.isEmpty) return [];
    return [
      {'id': 0, 'name': name, 'show_name': name.isNotEmpty, 'text': t, 'logo': null, 'alt': ''}
    ];
  }
  return [];
}

Map<String, Object?> resolveSlots(List<String> keys, {String variant = 's', bool countStats = true}) {
  final st = db.allSettings();
  final t = now();
  final slots = {for (final r in db.q('SELECT * FROM promo_slots')) r['key']: r};
  final sponsors = visibleSponsors(t);
  final out = <String, Object?>{};
  final stats = <(String, Object?)>[];
  for (final key in keys) {
    final slot = slots[key];
    if (slot == null || !slot.t('enabled') || truthy(st['promo_global_off'])) {
      out[key] = {'mode': 'hidden'};
      continue;
    }
    var items = <Map<String, Object?>>[];
    final maxItems = slot.i('max_items') > 1 ? slot.i('max_items') : 1;
    for (final sp in sponsors) {
      Object? sl;
      try {
        sl = pyLoads((pyOr(sp['slots_json'], '[]')) as String);
      } on FormatException {
        sl = [];
      }
      if (!(sl is List && sl.contains(key) || sl is Map && sl.containsKey(key) || sl is String && sl.contains(key))) continue;
      items.add({
        'id': sp['id'], 'name': sp['name'], 'show_name': sp.t('show_name') || !sp.t('logo_key'),
        'text': sp['short_text'], 'logo': logoUrl(sp['logo_key'], variant), 'alt': pyOr(sp['alt_text'], sp['name']),
        'tier': pyOr(sp['tier_name'], ''),
      });
      if (items.length >= maxItems) break;
    }
    Object? mode = 'sponsors';
    if (items.isEmpty) {
      mode = st.containsKey('promo_default_mode') ? st['promo_default_mode'] : 'hidden';
      items = _fallbackItems(mode, st, variant);
      if (items.isEmpty) {
        out[key] = {'mode': 'hidden'};
        continue;
      }
    }
    out[key] = {
      'mode': mode, 'items': items, 'rotate_sec': slot['rotate_sec'], 'per_page': slot['per_page'],
      'label': mode == 'sponsors' ? '협찬' : '',
    };
    if (countStats && truthy(st.containsKey('promo_stats_enabled') ? st['promo_stats_enabled'] : true)) {
      final perPage = slot.i('per_page') > 1 ? slot.i('per_page') : 1;
      for (final it in items.take(perPage)) {
        stats.add((key, it['id']));
      }
    }
  }
  if (stats.isNotEmpty) {
    final day = strftime('%Y-%m-%d');
    db.tx((c) {
      for (final (slotKey, sid) in stats) {
        c.exec(
            'INSERT INTO promo_stats(day,slot,sponsor_id,count) VALUES(?,?,?,1) '
            'ON CONFLICT(day,slot,sponsor_id) DO UPDATE SET count=count+1',
            [day, slotKey, sid]);
      }
    });
  }
  return out;
}

Map<String, Object?> eventInfo([String variant = 's']) {
  final st = db.allSettings();
  Object? g(String k) => st.containsKey(k) ? st[k] : '';
  return {
    'event_name': g('event_name'),
    'host_text': g('host_text'),
    'host_logo': logoUrl(st['host_logo_key'], variant),
    'organizer_text': g('organizer_text'),
    'organizer_logo': logoUrl(st['organizer_logo_key'], variant),
    'academy_name': g('academy_name'),
    'academy_text': g('academy_text'),
    'academy_logo': logoUrl(st['academy_logo_key'], variant),
  };
}

// ---------------- 이력 / 되돌리기 ----------------

Map<String, Object?> snapshot() {
  final st = db.allSettings();
  return {
    'version': 1,
    'settings': {for (final k in promoSettingKeys) k: st[k]},
    'tiers': [for (final r in db.q('SELECT * FROM sponsor_tiers ORDER BY sort_order')) r.toMap()],
    'slots': [for (final r in db.q('SELECT * FROM promo_slots ORDER BY sort_order')) r.toMap()],
    'sponsors': [for (final r in db.q('SELECT * FROM sponsors ORDER BY id')) r.toMap()],
    'product_links': [for (final r in db.q('SELECT id, sponsor_id, show_sponsor FROM products')) r.toMap()],
  };
}

void recordHistory(String summary) {
  db.tx((c) {
    c.exec('INSERT INTO promo_history(at,summary,snapshot_json) VALUES(?,?,?)', [now(), pyLeft(summary, 200), pyDumps(snapshot())]);
    c.exec('DELETE FROM promo_history WHERE id NOT IN (SELECT id FROM promo_history ORDER BY id DESC LIMIT 200)');
  });
}

const List<String> sponsorCols = [
  'name', 'memo', 'logo_key', 'logo_w', 'logo_h', 'alt_text', 'short_text', 'long_text', 'show_name',
  'tier_id', 'slots_json', 'sort_order', 'active', 'archived', 'start_at', 'end_at', 'website', 'is_sample',
];

/// restore: 같은 id 는 되돌리고, 이후 생긴 협찬사는 보관(삭제 안 함). import: 기존 협찬사 보관 + 새로 추가.
Map<Object?, Object?> applySnapshot(Map snap, {String mode = 'restore'}) {
  final t = now();
  return db.tx((c) {
    final settings = (pyOr(snap['settings'], const {}) as Map);
    settings.forEach((k, v) {
      if (promoSettingKeys.contains(k)) db.setSetting(k as String, v, c);
    });
    final tierMap = <Object?, Object?>{};
    for (final tt in (pyOr(snap['tiers'], const []) as List)) {
      final tm = tt as Map;
      final row = c.select1('SELECT id FROM sponsor_tiers WHERE name=?', [tm['name']]);
      if (row != null) {
        c.exec('UPDATE sponsor_tiers SET sort_order=?, archived=? WHERE id=?', [tm['sort_order'], tm['archived'] ?? 0, row['id']]);
        tierMap[tm['id']] = row['id'];
      } else {
        final cur = c.exec('INSERT INTO sponsor_tiers(name,sort_order,archived) VALUES(?,?,?)', [tm['name'], tm['sort_order'], tm['archived'] ?? 0]);
        tierMap[tm['id']] = cur.lastRowId;
      }
    }
    for (final s in (pyOr(snap['slots'], const []) as List)) {
      final sm = s as Map;
      c.exec('UPDATE promo_slots SET enabled=?, max_items=?, per_page=?, rotate_sec=? WHERE key=?',
          [sm['enabled'], sm['max_items'], sm['per_page'], sm['rotate_sec'], sm['key']]);
    }
    final sponsors = (pyOr(snap['sponsors'], const []) as List).cast<Map>();
    final snapIds = {for (final s in sponsors) s['id']};
    final idMap = <Object?, Object?>{};
    if (mode == 'import') c.exec('UPDATE sponsors SET active=0, archived=1, updated_at=? WHERE archived=0', [t]);
    for (final s in sponsors) {
      final vals = {for (final k in sponsorCols) k: s[k]};
      vals['tier_id'] = tierMap[s['tier_id']];
      final exists = mode == 'restore' ? c.select1('SELECT id FROM sponsors WHERE id=?', [s['id']]) : null;
      final values = [for (final k in sponsorCols) vals[k]];
      if (exists != null) {
        final sets = sponsorCols.map((k) => '$k=?').join(',');
        c.exec('UPDATE sponsors SET $sets, updated_at=? WHERE id=?', [...values, t, s['id']]);
        idMap[s['id']] = s['id'];
      } else {
        final cur = c.exec(
            'INSERT INTO sponsors(${sponsorCols.join(',')},created_at,updated_at) VALUES(${List.filled(sponsorCols.length, '?').join(',')},?,?)',
            [...values, t, t]);
        idMap[s['id']] = cur.lastRowId;
      }
    }
    if (mode == 'restore') {
      if (snapIds.isNotEmpty) {
        c.exec('UPDATE sponsors SET active=0, archived=1, updated_at=? WHERE id NOT IN (${List.filled(snapIds.length, '?').join(',')})',
            [t, ...snapIds]);
      } else {
        c.exec('UPDATE sponsors SET active=0, archived=1, updated_at=?', [t]);
      }
      for (final pl in (pyOr(snap['product_links'], const []) as List)) {
        final m = pl as Map;
        c.exec('UPDATE products SET sponsor_id=?, show_sponsor=? WHERE id=?', [m['sponsor_id'], m['show_sponsor'], m['id']]);
      }
    }
    return idMap;
  });
}

// ---------------- 내보내기 / 가져오기 ----------------

Uint8List exportZip() {
  final snap = snapshot();
  final keys = <String>{
    for (final s in (snap['sponsors'] as List).cast<Map>())
      if (truthy(s['logo_key'])) s['logo_key'] as String
  };
  final settings = snap['settings'] as Map;
  for (final k in ['host_logo_key', 'organizer_logo_key', 'academy_logo_key']) {
    if (truthy(settings[k])) keys.add(settings[k] as String);
  }
  final arc = Archive();
  arc.addFile(ArchiveFile.bytes('promo_settings.json', utf8.encode(pyDumps(snap, indent: 2))));
  arc.addFile(ArchiveFile.bytes('README.txt',
      utf8.encode('크리스마스 미션 게임 협찬·홍보 설정 내보내기 파일입니다. 관리자 화면 > 협찬·홍보 관리 > 가져오기 로 적용하세요.\n')));
  for (final k in keys) {
    for (final f in logoFiles(k)) {
      if (f.contains('_orig.')) arc.addFile(ArchiveFile.bytes('logos/$f', File(p.join(promoDir(), f)).readAsBytesSync()));
    }
  }
  return ZipEncoder().encodeBytes(arc);
}

int importZip(List<int> data) {
  if (data.length > 60 * 1024 * 1024) throw UploadError('가져오기 파일이 너무 큽니다.');
  Archive z;
  try {
    z = ZipDecoder().decodeBytes(data);
  } catch (_) {
    throw UploadError('zip 파일이 아닙니다.');
  }
  final settingsFile = z.findFile('promo_settings.json');
  if (settingsFile == null) throw UploadError('promo_settings.json 이 없는 파일입니다.');
  final snap = Map<String, Object?>.from(jsonDecode(utf8.decode(settingsFile.content)) as Map);
  for (final f in z.files) {
    final name = f.name;
    if (!name.startsWith('logos/') || name.endsWith('/')) continue;
    if (f.size > maxUploadBytes) continue;
    processImage(f.content, filename: p.basename(name));
  }
  for (final s in (pyOr(snap['sponsors'], const []) as List).cast<Map>()) {
    for (final k in ['name', 'memo', 'alt_text', 'short_text', 'long_text', 'website']) {
      s[k] = cleanText(s[k], k);
    }
    if (truthy(s['logo_key']) && logoUrl(s['logo_key']) == null) s['logo_key'] = null;
  }
  final settings = (pyOr(snap['settings'], <String, Object?>{}) as Map);
  for (final k in settings.keys.toList()) {
    if ((k as String).endsWith('_logo_key') && truthy(settings[k]) && logoUrl(settings[k]) == null) {
      settings[k] = null;
    } else if (limits.containsKey(k)) {
      settings[k] = cleanText(settings[k], k);
    }
  }
  snap.remove('product_links');
  recordHistory('가져오기 전 자동 저장');
  applySnapshot(snap, mode: 'import');
  recordHistory('홍보 설정 가져오기');
  return (pyOr(snap['sponsors'], const []) as List).length;
}

/// Python csv.writer 한 줄 (기본 방언: 필요할 때만 따옴표, 줄끝 \r\n).
String csvRow(List<Object?> cells) {
  String cell(Object? v) {
    final s = v == null ? '' : pyStr(v);
    if (s.contains(',') || s.contains('"') || s.contains('\n') || s.contains('\r')) return '"${s.replaceAll('"', '""')}"';
    return s;
  }

  return '${cells.map(cell).join(',')}\r\n';
}

String statsCsv() {
  final names = {for (final r in db.q('SELECT id,name FROM sponsors')) r['id']: r['name']};
  final labels = {for (final r in db.q('SELECT key,label FROM promo_slots')) r['key']: r['label']};
  final sb = StringBuffer('﻿');
  sb.write(csvRow(['날짜', '노출 위치', '협찬사', '노출(제공) 횟수']));
  for (final r in db.q('SELECT * FROM promo_stats ORDER BY day, slot, sponsor_id')) {
    sb.write(csvRow([
      r['day'],
      labels.containsKey(r['slot']) ? labels[r['slot']] : r['slot'],
      truthy(r['sponsor_id']) ? (names.containsKey(r['sponsor_id']) ? names[r['sponsor_id']] : '기본 표시(학원/모집/축하)') : '기본 표시(학원/모집/축하)',
      r['count'],
    ]));
  }
  return sb.toString();
}
