/// 데이터 교체 실행기 (Python app/data_migrations.py 전체).
/// `<프로그램>/seed/migrations/*.json` 을 이름 순서로 1회씩 적용(적용 전 DB 백업). 학생 기록·별·코인은 바꾸지 않는다.
library;

import 'dart:convert';
import 'dart:io';

import 'package:cg_core/cg_core.dart';
import 'package:path/path.dart' as p;

import 'clock.dart';
import 'config.dart';
import 'db.dart' as db;
import 'games_registry.dart' as games_registry;

String migDir() => p.join(Config.instance.seedDir, 'migrations');

void _notice(db.Conn c, String text, String migId) {
  final notes = List<Object?>.from((pyOr(db.getSetting('admin_notices', []), []) as List));
  if (!notes.any((n) => n is Map && n['text'] == text)) {
    notes.add({'id': '$migId:${notes.length}', 'text': text, 'at': now()});
    db.setSetting('admin_notices', notes, c);
  }
}

String _addGame(db.Conn c, Map st, String migId) {
  if (c.select1('SELECT 1 FROM games WHERE id=?', [st['id']]) != null) return '있음';
  final mod = games_registry.getModule(st['module'] as String?);
  if (mod == null) {
    _notice(c, "게임 모듈 '${st['module']}' 을(를) 찾을 수 없어 '${pyStr(st['name'])}' 을(를) 추가하지 못했습니다.", migId);
    return '모듈 없음';
  }
  final man = games_registry.manifestOf(mod);
  final rw = (man['default_rewards'] ?? const {}) as Map;
  final like = c.select1('SELECT sort_order FROM games WHERE id=?', [st['sort_like']]);
  final order = like != null ? like['sort_order'] : c.scalar('SELECT COALESCE(MAX(sort_order),0)+10 FROM games');
  final active = (truthy(st['active']) && mod['valid'] == true) ? 1 : 0;
  final t = now();
  c.exec(
      'INSERT INTO games(id,module,name,description,howto,icon_emoji,orientation,coins_by_stars_json,reward_limit,'
      'min_stars_complete,active,sort_order,created_at,updated_at) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?)',
      [
        st['id'], mod['name'], pyOr(st['name'], man['title'] ?? ''), man['description'] ?? '', man['howto'] ?? '',
        man['icon_emoji'] ?? '🎄', man['orientation'] ?? 'portrait', pyDumps(rw['coins_by_stars'] ?? [0, 10, 20, 30]),
        pyInt(rw['reward_limit'] ?? 1), pyInt(rw['min_stars_complete'] ?? 1), active, order, t, t,
      ]);
  return '추가${active == 1 ? ' · 켬' : ''}';
}

String _relinkTag(db.Conn c, Map st, String migId) {
  final t = c.select1('SELECT * FROM tags WHERE code=?', [st['code']]);
  if (t == null) return '태그 없음';
  if (t['game_id'] == st['to']) return '이미 연결';
  if (t['kind'] == 'GAME' && ((pyOr(st['from'], const []) as List).contains(t['game_id']))) {
    c.exec('UPDATE tags SET game_id=?, name=? WHERE code=?', [st['to'], pyOr(st['name'], t['name']), st['code']]);
    return '다시 연결';
  }
  if (truthy(st['notice'])) _notice(c, st['notice'] as String, migId);
  return '알림만';
}

String _archiveGame(db.Conn c, Map st, String migId) {
  final g = c.select1('SELECT * FROM games WHERE id=?', [st['id']]);
  if (g == null) return '없음';
  if (g.t('archived')) return '이미 보관';
  if (truthy(st['unless_tagged']) && c.select1('SELECT 1 FROM tags WHERE game_id=? AND active=1', [st['id']]) != null) {
    if (truthy(st['notice'])) _notice(c, st['notice'] as String, migId);
    return '태그 연결 중 → 알림만';
  }
  c.exec('UPDATE games SET archived=1, active=0, updated_at=? WHERE id=?', [now(), st['id']]);
  return '보관';
}

const Map<String, String Function(db.Conn, Map, String)> ops = {
  'add_game': _addGame,
  'relink_tag': _relinkTag,
  'archive_game': _archiveGame,
};

final RegExp _alnum = RegExp(r'[\p{L}\p{N}]', unicode: true);

/// run_all() → [(id, log)] (Python 튜플 목록)
List<PyTuple> runAll() {
  final dir = Directory(migDir());
  if (!dir.existsSync()) return [];
  final done = Map<String, Object?>.from((pyOr(db.getSetting('data_migrations_done', {}), {}) as Map));
  final results = <PyTuple>[];
  final names = dir.listSync().map((e) => p.basename(e.path)).where((n) => n.endsWith('.json')).toList()..sort();
  for (final name in names) {
    final mig = jsonDecode(File(p.join(dir.path, name)).readAsStringSync()) as Map;
    final mid = pyStr(pyOr(mig['id'], name));
    if (done.containsKey(mid)) continue;
    final safe = mid.split('').map((ch) => _alnum.hasMatch(ch) ? ch : '_').join();
    final backup = db.backupDb('before_${pyLeft(safe, 40)}');
    final log = <String>[];
    db.tx((c) {
      for (final st in (mig['steps'] as List? ?? const [])) {
        final m = st as Map;
        final fn = ops[m['op']];
        log.add('${pyStr(m['op'])}: ${fn != null ? fn(c, m, mid) : '알 수 없는 동작'}');
      }
      done[mid] = {'at': now(), 'backup': backup, 'log': log, 'description': mig['description'] ?? ''};
      db.setSetting('data_migrations_done', done, c);
      db.logAdmin('data_migration', '$mid: ${pyRepr(log)}', c);
    });
    results.add(PyTuple([mid, log]));
  }
  return results;
}
