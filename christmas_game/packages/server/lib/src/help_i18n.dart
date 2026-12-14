/// v3.4 도움말 번역(한국어 기본 + 러시아어·중국어 간체) (Python app/help_i18n.py 전체).
///
/// - 메뉴·버튼·게임 내용은 번역하지 않는다. 도움말(핵심 안내 문구, 그림 설명 카드의 작은 번역 줄)만 번역한다.
/// - 핵심 도움말 기본값: <프로그램>/seed/help_texts.json. 관리자가 고친 값은 settings["help_texts"] = {key: {ko, ru, zh}}
///   로 저장되고 기본값 위에 덮어쓴다. 번역이 비어 있으면 항상 한국어로 보여 준다(빈 화면 금지).
/// - 학생의 도움말 언어: 기기(localStorage) + 로그인 학생은 students.help_lang.
/// - 모든 문구는 일반 텍스트로 정리하고, 화면에서는 textContent 로만 출력한다.
library;

import 'dart:convert';
import 'dart:io';

import 'package:cg_core/cg_core.dart';
import 'package:path/path.dart' as p;

import 'config.dart';
import 'db.dart' as db;
import 'helpers.dart';
import 'web.dart';

const List<String> langs = ['ko', 'ru', 'zh'];
const List<String> transLangs = ['ru', 'zh'];
const Map<String, String> langNames = {'ko': '한국어', 'ru': 'Русский', 'zh': '中文'};
const int textMax = 200;
const String settingKey = 'help_texts';

String seedFile() => p.join(Config.instance.seedDir, 'help_texts.json');

DateTime? _seedMtime;
List<Map<String, Object?>> _seedItems = [];

/// 제어 문자 제거·한 줄 정리. (정리된 글, 잘렸는지)
(String, bool) cleanText(Object? s, [int limit = textMax]) {
  var t = String.fromCharCodes(pyStr(s ?? '').runes.map((r) => r < 0x20 ? 0x20 : r)).trim();
  t = pySplitWs(t).join(' ');
  return (pyLeft(t, limit), pyLen(t) > limit);
}

String? normLang(Object? v) {
  var s = pyStr(v ?? '').trim().toLowerCase();
  if (const ['zh-cn', 'zh_cn', 'zh-hans', 'cn'].contains(s)) s = 'zh';
  if (s == 'ru-ru') s = 'ru';
  return langs.contains(s) ? s : null;
}

/// 기본 도움말 목록(seed JSON). 파일이 바뀌면 다시 읽는다.
List<Map<String, Object?>> seedItems() {
  final f = File(seedFile());
  final DateTime mt;
  try {
    mt = f.lastModifiedSync();
  } on FileSystemException {
    return [];
  }
  if (mt != _seedMtime) {
    try {
      final data = jsonDecode(f.readAsStringSync());
      final items = <Map<String, Object?>>[];
      final src = data is Map ? data['items'] : null;
      for (final it in (src is List ? src : const [])) {
        if (it is! Map) continue;
        final key = pyStr(pyOr(it['key'], '')).trim();
        if (key.isEmpty) continue;
        final row = <String, Object?>{
          'key': key,
          'icon': cleanText(it['icon'], 8).$1,
          'label': cleanText(it['label'], 60).$1,
          'ui': truthy(it['ui']), // ui=true: 도움말 창 고정 문구(제목·닫기 등), 목록에는 안 나옴
        };
        for (final lg in langs) {
          row[lg] = cleanText(it[lg]).$1;
        }
        items.add(row);
      }
      _seedItems = items;
      _seedMtime = mt;
    } catch (_) {
      return [];
    }
  }
  return [for (final x in _seedItems) Map.of(x)];
}

Map<String, Object?> overrides() {
  final v = pyOr(db.getSetting(settingKey, {}), {});
  return v is Map ? Map<String, Object?>.from(v) : {};
}

/// 기본값 + 관리자 수정값. 각 항목: key, icon, label, ko, ru, zh, default{ko,ru,zh}, custom.
List<Map<String, Object?>> mergedItems() {
  final over = overrides();
  final out = <Map<String, Object?>>[];
  for (final it in seedItems()) {
    final o = over[it['key']] is Map ? over[it['key']] as Map : const {};
    final row = Map<String, Object?>.of(it);
    row['default'] = {for (final lg in langs) lg: it[lg]};
    var custom = false;
    for (final lg in langs) {
      if (o.containsKey(lg) && o[lg] != null) {
        row[lg] = cleanText(o[lg]).$1;
        custom = custom || row[lg] != it[lg];
      }
    }
    if ((row['ko'] as String).isEmpty) row['ko'] = it['ko']; // 한국어는 절대 비지 않게
    row['custom'] = custom;
    out.add(row);
  }
  return out;
}

/// 학생 화면용: (언어, 도움말 항목 목록, 도움말 창 고정 문구). 번역이 없으면 한국어(fallback=true).
(String, List<Map<String, Object?>>, Map<String, Object?>) resolve(Object? lang, [List<String>? keys]) {
  final lg = normLang(lang) ?? 'ko';
  final allItems = mergedItems();
  var items = [for (final x in allItems) if (x['ui'] != true) x];
  if (keys != null && keys.isNotEmpty) {
    final want = [for (final k in keys) if (k.isNotEmpty) k];
    final by = {for (final x in items) x['key']: x};
    items = [for (final k in want) if (by.containsKey(k)) by[k]!];
  }
  Map<String, Object?> one(Map<String, Object?> it) {
    final t = pyStr(pyOr(it[lg], ''));
    return {
      'key': it['key'], 'icon': it['icon'], 'ko': it['ko'], 'text': t.isNotEmpty ? t : it['ko'],
      'lang': t.isNotEmpty ? lg : 'ko', 'fallback': lg != 'ko' && t.isEmpty,
    };
  }

  final ui = {for (final x in allItems) if (x['ui'] == true) x['key'] as String: one(x)};
  return (lg, [for (final x in items) one(x)], ui);
}

/// 관리자 입력 {key: {ko, ru, zh}} → (저장할 override, 오류 목록). 기본값과 같은 값은 저장하지 않는다.
(Map<String, Object?>?, List<String>) cleanAdminInput(Object? data) {
  final errs = <String>[];
  if (data is! Map) return (null, ['형식이 올바르지 않습니다']);
  final seed = {for (final x in seedItems()) x['key'] as String: x};
  final cur = overrides();
  final out = <String, Object?>{
    for (final e in cur.entries)
      if (seed.containsKey(e.key) && e.value is Map) e.key: Map<String, Object?>.from(e.value as Map)
  };
  for (final e in data.entries) {
    final key = pyStr(e.key);
    final vals = e.value;
    if (!seed.containsKey(key)) {
      errs.add('알 수 없는 도움말 항목: $key');
      continue;
    }
    final label = seed[key]!['label'];
    if (vals is! Map) {
      errs.add('$label: 형식이 올바르지 않습니다');
      continue;
    }
    final row = <String, Object?>{};
    for (final lg in langs) {
      if (!vals.containsKey(lg)) continue;
      final (t, cut) = cleanText(vals[lg]);
      if (cut) {
        errs.add('$label (${langNames[lg]}): $textMax자 이내로 써 주세요');
        continue;
      }
      if (lg == 'ko' && t.isEmpty) {
        errs.add('$label: 한국어 문구는 비울 수 없습니다');
        continue;
      }
      if (t != seed[key]![lg]) row[lg] = t;
    }
    final merged = Map<String, Object?>.from((out[key] as Map?) ?? const {});
    for (final lg in langs) {
      if (vals.containsKey(lg)) merged.remove(lg);
    }
    merged.addAll(row);
    if (merged.isNotEmpty) {
      out[key] = merged;
    } else {
      out.remove(key);
    }
  }
  return (out, errs);
}

String? studentLang(db.Row? st) => (st != null && st.has('help_lang')) ? normLang(st['help_lang']) : null;

List<Map<String, String>> _langList() => [for (final c in langs) {'code': c, 'name': langNames[c]!}];

// ---------------------------------------------------------------- 라우트

void register(App app) {
  app.get('/me', (req) {
    if (currentStudent(req) == null) return redirect('/login?next=/me');
    return page('me.html');
  });

  app.get('/api/help', (req) {
    final keys = [for (final k in pyStr(pyOr(req.arg('keys'), '')).split(',')) if (k.trim().isNotEmpty) k.trim()];
    final (lang, items, ui) = resolve(req.arg('lang'), keys.isEmpty ? null : keys);
    return jsonResponse({'ok': true, 'lang': lang, 'langs': _langList(), 'items': items, 'ui': ui},
        headers: {'cache-control': 'no-store'});
  });

  app.get('/api/me/help_lang', studentRequired((req, st) => jsonResponse({'ok': true, 'help_lang': studentLang(st)})));

  app.post('/api/me/help_lang', studentRequired((req, st) {
    final lang = normLang(req.body()['lang']);
    if (lang == null) return err('지원하지 않는 언어예요.');
    db.tx((c) => c.exec('UPDATE students SET help_lang=? WHERE id=?', [lang, st['id']]));
    return jsonResponse({'ok': true, 'help_lang': lang});
  }));

  app.get('/api/admin/help_texts', adminRequired((req) => jsonResponse({
        'ok': true, 'items': mergedItems(), 'max': textMax, 'langs': _langList(),
        'review_note': '러시아어·중국어 번역은 원어민 교사 검수 필요',
      })));

  app.post('/api/admin/help_texts', adminRequired((req) {
    final b = req.body();
    if (truthy(b['reset'])) {
      final key = b['key'];
      var cur = overrides();
      if (truthy(key)) {
        cur.remove(key);
      } else {
        cur = {};
      }
      db.tx((c) {
        db.setSetting(settingKey, cur, c);
        db.logAdmin('help_texts_reset', truthy(key) ? pyStr(key) : 'all', c);
      });
      return jsonResponse({'ok': true, 'message': '기본 번역으로 되돌렸습니다.', 'items': mergedItems()});
    }
    final (out, errs) = cleanAdminInput(b['items']);
    if (errs.isNotEmpty) return err(errs.take(5).join(' / '));
    final itemKeys = (pyOr(b['items'], const {}) as Map).keys.map(pyStr).toList()..sort();
    db.tx((c) {
      db.setSetting(settingKey, out, c);
      db.logAdmin('help_texts', pyLeft(itemKeys.join(','), 200), c);
    });
    return jsonResponse({'ok': true, 'message': '도움말 번역을 저장했습니다.', 'items': mergedItems()});
  }));
}
