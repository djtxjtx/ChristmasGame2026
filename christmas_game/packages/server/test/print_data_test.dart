// v4.0 PDF 인쇄용 데이터 `/api/admin/print_data/<종류>` — 관리자 전용, 로그인 카드 localhost 전용,
// HTML 인쇄 페이지와 같은 값(태그 URL·로그인 URL·PIN·Wi-Fi QR 글·협찬 슬롯)인지 확인한다.
import 'dart:convert';
import 'dart:io';

import 'package:cg_server/src/bootstrap.dart' as bootstrap;
import 'package:cg_server/src/config.dart';
import 'package:cg_server/src/db.dart' as db;
import 'package:cg_server/src/netinfo.dart' as netinfo;
import 'package:cg_server/src/roster.dart' as roster;
import 'package:cg_server/src/server.dart' as server;
import 'package:cg_server/src/web.dart';
import 'package:path/path.dart' as p;
import 'package:shelf/shelf.dart' as shelf;
import 'package:test/test.dart';

late App app;
late Directory tmp;

class Client {
  final String remote;
  final Map<String, String> cookies = {};
  Client([this.remote = '127.0.0.1']);

  Future<(int, Map<String, Object?>)> call(String method, String path, [Object? body]) async {
    final h = {
      'host': '127.0.0.1:8080',
      testRemoteAddrHeader: remote,
      'x-cg': '1',
      if (body != null) 'content-type': 'application/json',
      if (cookies.isNotEmpty) 'cookie': cookies.entries.map((e) => '${e.key}=${e.value}').join('; '),
    };
    final r = await app.call(shelf.Request(method, Uri.parse('http://127.0.0.1:8080$path'), headers: h, body: body == null ? null : jsonEncode(body)));
    for (final c in r.headersAll['set-cookie'] ?? const <String>[]) {
      final kv = c.split(';').first;
      final i = kv.indexOf('=');
      cookies[kv.substring(0, i)] = kv.substring(i + 1);
    }
    final text = await r.readAsString();
    Map<String, Object?> data;
    try {
      data = (jsonDecode(text) as Map).cast<String, Object?>();
    } catch (_) {
      data = {'_raw': text};
    }
    return (r.statusCode, data);
  }
}

void main() {
  late Client admin;
  setUpAll(() async {
    tmp = Directory.systemTemp.createTempSync('cg_print_data_test_');
    final prog = p.normalize(p.join(Directory.current.path, 'assets'));
    Config.init(dataDir: p.join(tmp.path, 'data'), programDir: prog, webDir: p.join(tmp.path, 'web'), env: {'CG_TEST_HOOKS': '1'});
    bootstrap.initAll(backup: false);
    app = server.createApp();
    admin = Client();
    final (st, d) = await admin.call('POST', '/api/admin/setup', {'password': 'secret123'});
    expect(st, 200, reason: '$d');
    await roster.registerRows([
      {'name': '김산타', 'grade': '초3', 'pin': '5823'},
      {'name': '이루돌', 'grade': '중1', 'pin': ''},
    ]);
    db.setSetting('wifi_ssid', '학원 WiFi');
    db.setSetting('wifi_password', 'pw;1234');
  });
  tearDownAll(() {
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  test('관리자 로그인 없으면 401', () async {
    final (st, d) = await Client().call('GET', '/api/admin/print_data/tags');
    expect(st, 401);
    expect(d['admin_login'], true);
  });

  test('태그 카드: 활성 태그, URL 은 태그 코드만, 보물은 뒤로, JOIN 에 Wi-Fi QR 글', () async {
    final (st, d) = await admin.call('GET', '/api/admin/print_data/tags');
    expect(st, 200);
    final cards = (d['cards'] as List).cast<Map>();
    expect(cards, isNotEmpty);
    for (final c in cards) {
      final t = db.q1('SELECT * FROM tags WHERE code=?', [c['code']])!;
      if (c['url'] != null) expect(c['url'], netinfo.tagUrl(t));
      if (c['qr'] != null) expect(c['qr'], c['url']);
    }
    final kinds = [for (final c in cards) c['kind']];
    final firstTreasure = kinds.indexOf('TREASURE');
    if (firstTreasure >= 0) expect(kinds.sublist(firstTreasure).every((k) => k == 'TREASURE'), true);
    expect(d['wifi_qr'], roster.wifiQrText());
    expect(d['wifi_qr'] as String, startsWith('WIFI:'));
    expect((d['promo'] as Map)['mode'], isNotNull);
    final (_, j) = await admin.call('GET', '/api/admin/print_data/tags?codes=JOIN');
    expect([for (final c in (j['cards'] as List).cast<Map>()) c['code']], ['JOIN']);
  });

  test('로그인 카드: localhost 만, PIN·로그인 URL, 토큰 발급', () async {
    final ids = [for (final r in db.q('SELECT id FROM students ORDER BY id')) r['id']];
    final (st, d) = await admin.call('GET', '/api/admin/print_data/login_cards?ids=${ids.join(',')}');
    expect(st, 200, reason: '$d');
    final s = (d['students'] as List).cast<Map>();
    expect(s.length, 2);
    expect(s[0]['name'], '김산타');
    expect(s[0]['pin'], '5823');
    final tok = db.q1('SELECT login_token FROM students WHERE id=?', [ids[0]])!['login_token'] as String;
    expect(s[0]['login_url'], roster.loginUrl(tok));
    expect(d['per_page'], 8);
    // 원격 관리 기기(다른 IP)에서는 거부
    final remote = Client('192.168.0.50')..cookies.addAll(admin.cookies);
    final (st2, d2) = await remote.call('GET', '/api/admin/print_data/login_cards?ids=all');
    expect(st2, 403);
    expect(d2['error'], contains('localhost'));
  });

  test('포스터·시상·인증서·순서표·미수령', () async {
    final (st, poster) = await admin.call('GET', '/api/admin/print_data/poster');
    expect(st, 200);
    expect(poster['wifi_password'], 'pw;1234');
    expect(poster['join_url'], roster.joinUrl());
    final (_, aw) = await admin.call('GET', '/api/admin/print_data/awards');
    expect(aw['bands'], isA<List>());
    final (_, ce) = await admin.call('GET', '/api/admin/print_data/certificates?names=김산타');
    expect([for (final r in (ce['rows'] as List).cast<Map>()) r['name']], ['김산타']);
    final (_, ce2) = await admin.call('GET', '/api/admin/print_data/certificates?done_only=1');
    expect(ce2['rows'], isEmpty);
    final (_, to) = await admin.call('GET', '/api/admin/print_data/tag_order');
    final rows = (to['rows'] as List).cast<Map>();
    expect(rows.first['n'], 1);
    expect(rows.first['url'], contains('/t/'));
    final (_, un) = await admin.call('GET', '/api/admin/print_data/unpicked');
    expect(un['rows'], isEmpty);
    final (st404, _) = await admin.call('GET', '/api/admin/print_data/nope');
    expect(st404, 404);
  });

  test('Wi-Fi 이름이 없으면 포스터는 오류', () async {
    db.setSetting('wifi_ssid', '');
    final (st, d) = await admin.call('GET', '/api/admin/print_data/poster');
    expect(st, 400);
    expect(d['error'], contains('Wi-Fi'));
    db.setSetting('wifi_ssid', '학원 WiFi');
  });
}
