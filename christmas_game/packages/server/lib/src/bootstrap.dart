/// 처음 실행 시 기본 설정과 초기 구성안 (Python app/bootstrap.py). 이미 있는 값은 덮어쓰지 않는다.
library;

import 'dart:convert';
import 'dart:io';

import 'package:cg_core/cg_core.dart';
import 'package:path/path.dart' as p;

import 'announce.dart' as announce;
import 'clock.dart';
import 'config.dart';
import 'data_migrations.dart' as data_migrations;
import 'db.dart' as db;
import 'event_state.dart' as event_state;
import 'final_results.dart' as final_results;
import 'helpreq.dart' as helpreq;
import 'games_registry.dart' as games_registry;
import 'levels.dart' as levels;
import 'pickup.dart' as pickup;
import 'security.dart' as security;
import 'tag_setup.dart' as tag_setup;
import 'treasure.dart' as treasure;

const Map<String, Object?> defaultSettings = {
  'port': defaultPort,
  'host_ip_override': '',
  'mode': 'tour',
  'qr_enabled': true,
  'tag_token_in_url': false,
  'all_complete_bonus': 0,
  'max_pause_sec': 300,
  'session_idle_expire_sec': 900,
  'allow_signup': true,
  'login_qr_enabled': true,
  'show_ranking_to_students': true,
  'ranking_size': 20,
  'promo_default_mode': 'hidden',
  'promo_global_off': false,
  'promo_stats_enabled': true,
  'event_name': '크리스마스 마법 대모험 2026',
  'host_text': '',
  'host_logo_key': null,
  'organizer_text': '',
  'organizer_logo_key': null,
  'academy_name': '',
  'academy_text': '',
  'academy_logo_key': null,
  'recruit_text': '이 자리에서 함께할 협찬사를 기다립니다',
  'celebrate_text': '메리 크리스마스! 즐거운 미션 되세요',
  'promo_links_enabled': false,
  'duel_enabled': true,
  'level_down_coin_pct': 80,
  'level_up_coin_pct': 100,
  'allow_level_shift': true,
  'duel_max_bet': 50,
  'duel_tap_seconds': 10,
  'wifi_ssid': '',
  'wifi_password': '',
  'wifi_security': 'WPA',
  'wifi_hidden': false,
  'crowd_free_max': 2,
  'crowd_busy_min': 6,
};

const List<Map<String, Object?>> defaultRealGames = [
  {'id': 'r_box_ball', 'name': '엉덩이 상자 공 털기', 'coins': 30, 'stars': 1, 'ready_sec': 5, 'play_sec': 60, 'tag': 'REAL01'},
];

String seedFile() => p.join(Config.instance.seedDir, 'initial_setup.json');

void ensureDefaults() {
  final conn = db.connect();
  final existing = {for (final r in conn.select('SELECT key FROM settings')) r['key']};
  defaultSettings.forEach((k, v) {
    if (!existing.contains(k)) db.setSetting(k, v);
  });
  if (!existing.contains('real_games_seeded')) {
    final saved = db.getSetting('offline_activities');
    final acts = saved is List ? List<Object?>.from(saved) : <Object?>[];
    final names = {for (final a in acts) if (a is Map) a['name']};
    for (final g in defaultRealGames) {
      if (!names.contains(g['name'])) acts.add({for (final e in g.entries) if (e.key != 'tag') e.key: e.value});
      conn.exec("INSERT OR IGNORE INTO tags(code,name,kind,game_id,active,token,created_at) VALUES(?,?, 'REAL', ?, 1, ?, ?)",
          [g['tag'], g['name'], g['id'], security.tokenUrlsafe(6), now()]);
    }
    db.setSetting('offline_activities', acts);
    db.setSetting('real_games_seeded', true);
  }
  if (!existing.contains('secret_key')) db.setSetting('secret_key', security.tokenHex(32));
}

void seedIfEmpty() {
  final seed = jsonDecode(File(seedFile()).readAsStringSync()) as Map;
  final t = now();
  final mods = games_registry.loadModules();
  db.tx((c) {
    if (c.scalarInt('SELECT COUNT(*) FROM promo_slots') == 0) {
      var i = 0;
      for (final s in (seed['promo_slots'] as List).cast<Map>()) {
        c.exec('INSERT INTO promo_slots(key,label,enabled,max_items,per_page,rotate_sec,sort_order) VALUES(?,?,?,?,?,?,?)',
            [s['key'], s['label'], s['enabled'], s['max_items'], s['per_page'], s['rotate_sec'], i++]);
      }
    }
    if (c.scalarInt('SELECT COUNT(*) FROM sponsor_tiers') == 0) {
      var i = 0;
      for (final name in seed['sponsor_tiers'] as List) {
        c.exec('INSERT INTO sponsor_tiers(name,sort_order) VALUES(?,?)', [name, i++]);
      }
    }
    if (c.scalarInt('SELECT COUNT(*) FROM sponsors') == 0 && truthy(seed['sample_sponsor'])) {
      final s = seed['sample_sponsor'] as Map;
      c.exec(
          'INSERT INTO sponsors(name,memo,alt_text,short_text,long_text,slots_json,active,is_sample,created_at,updated_at,tier_id)'
          ' VALUES(?,?,?,?,?,?,0,1,?,?,(SELECT id FROM sponsor_tiers ORDER BY sort_order LIMIT 1 OFFSET 1))',
          [s['name'], s['memo'], s['alt_text'], s['short_text'], s['long_text'], pyDumps(s['slots']), t, t]);
    }
    if (c.scalarInt('SELECT COUNT(*) FROM games') == 0) {
      var i = 0;
      for (final g in (seed['games'] as List).cast<Map>()) {
        final mod = mods[g['module']];
        final man = mod == null ? const {} : games_registry.manifestOf(mod);
        final rewards = (man['default_rewards'] ?? const {}) as Map;
        final active = (truthy(g['active']) && mod != null && mod['valid'] == true) ? 1 : 0;
        c.exec(
            'INSERT INTO games(id,module,name,description,howto,icon_emoji,orientation,coins_by_stars_json,reward_limit,'
            'min_stars_complete,active,sort_order,created_at,updated_at) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?)',
            [
              g['id'], g['module'], g['name'], man['description'] ?? '', man['howto'] ?? '', man['icon_emoji'] ?? '🎄',
              man['orientation'] ?? 'portrait', pyDumps(rewards['coins_by_stars'] ?? [0, 10, 20, 30]),
              pyInt(rewards['reward_limit'] ?? 1), pyInt(rewards['min_stars_complete'] ?? 1), active, (i + 1) * 10, t, t,
            ]);
        i++;
        if (truthy(g['tag'])) {
          c.exec('INSERT OR IGNORE INTO tags(code,name,kind,game_id,active,token,created_at) VALUES(?,?,?,?,1,?,?)',
              [g['tag'], g['name'], 'GAME', g['id'], security.tokenUrlsafe(6), t]);
        }
      }
      for (final tg in (seed['special_tags'] as List).cast<Map>()) {
        c.exec('INSERT OR IGNORE INTO tags(code,name,kind,active,token,created_at) VALUES(?,?,?,1,?,?)',
            [tg['code'], tg['name'], tg['kind'], security.tokenUrlsafe(6), t]);
      }
    }
  });
}

/// init_all(backup) — 순서는 Python 과 같다(시작 백업 → 스키마 → 기본값 → 초기 구성 → 1회 데이터 옮기기 → 추가 표).
void initAll({bool backup = true}) {
  if (backup) db.backupDb('startup');
  db.initDb();
  ensureDefaults();
  seedIfEmpty();
  levels.migrateV6();
  data_migrations.runAll();
  event_state.ensureDefaults();
  final_results.ensureSchema();
  announce.ensureSchema();
  helpreq.ensureSchema();
  treasure.ensureSchema();
  tag_setup.ensureSchema();
  pickup.ensureSchema();
}
