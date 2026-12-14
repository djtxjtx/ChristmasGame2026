// 학생 웹(Flutter 빌드) 내려 주기 규칙 — apps/student_web/ROUTES.md + 캐시·미리 압축·CSP.
// 실제 App(createApp) 에 shelf 요청을 보내 확인한다. 데이터 폴더·웹 폴더는 임시 폴더.
import 'dart:convert';
import 'dart:io';

import 'package:cg_server/src/bootstrap.dart' as bootstrap;
import 'package:cg_server/src/config.dart';
import 'package:cg_server/src/db.dart' as db;
import 'package:cg_server/src/security.dart' as security;
import 'package:cg_server/src/server.dart' as server;
import 'package:cg_server/src/student_web.dart' as sw;
import 'package:cg_server/src/tag_setup.dart' as tag_setup;
import 'package:cg_server/src/web.dart';
import 'package:path/path.dart' as p;
import 'package:shelf/shelf.dart' as shelf;
import 'package:test/test.dart';

const _h1 = '0123456789abcdef';
const _h2 = 'fedcba9876543210';
const _indexHtml = '<!DOCTYPE html><html><head><base href="/"><link rel="icon" href="favicon.$_h1.png"></head><body>'
    '<script>(function(){window.x=1;})();</script><script src="flutter_bootstrap.$_h2.js" async></script></body></html>';

late App app;
late Directory tmp;

class Client {
  final Map<String, String> cookies = {};
  Future<shelf.Response> get(String path, {Map<String, String> headers = const {}, String method = 'GET'}) =>
      send(method, path, headers: headers);
  Future<shelf.Response> post(String path, Object body, {Map<String, String> headers = const {}}) =>
      send('POST', path, body: jsonEncode(body), headers: {'content-type': 'application/json', 'x-cg': '1', ...headers});

  Future<shelf.Response> send(String method, String path, {String? body, Map<String, String> headers = const {}}) async {
    final h = {
      'host': '127.0.0.1:8080',
      if (cookies.isNotEmpty) 'cookie': cookies.entries.map((e) => '${e.key}=${e.value}').join('; '),
      ...headers,
    };
    final r = await app.call(shelf.Request(method, Uri.parse('http://127.0.0.1:8080$path'), headers: h, body: body));
    for (final c in r.headersAll['set-cookie'] ?? const <String>[]) {
      final kv = c.split(';').first;
      final i = kv.indexOf('=');
      final v = kv.substring(i + 1);
      if (v.isEmpty) {
        cookies.remove(kv.substring(0, i));
      } else {
        cookies[kv.substring(0, i)] = v;
      }
    }
    return r;
  }
}

Future<List<int>> bodyOf(shelf.Response r) async => [for (final c in await r.read().toList()) ...c];

void _write(String rel, List<int> data) {
  final f = File(p.join(tmp.path, 'web', rel));
  f.parent.createSync(recursive: true);
  f.writeAsBytesSync(data);
}

void main() {
  setUpAll(() {
    tmp = Directory.systemTemp.createTempSync('cg_student_web_test_');
    final prog = p.normalize(p.join(Directory.current.path, 'assets'));
    _write('index.html', utf8.encode(_indexHtml));
    final js = utf8.encode('console.log("main");' * 200);
    _write('main.dart.$_h1.js', js);
    _write('main.dart.$_h1.js.gz', gzip.encode(js));
    _write('main.dart.$_h1.js.br', utf8.encode('BROTLI-BYTES'));
    _write('canvaskit.$_h2/canvaskit.wasm', List.filled(4000, 7));
    _write('canvaskit.$_h2/canvaskit.wasm.br', utf8.encode('BR-WASM'));
    _write('res.$_h1/assets/FontManifest.json', utf8.encode('[]'));
    _write('favicon.$_h1.png', List.filled(2000, 1));
    _write('favicon.$_h1.png.gz', utf8.encode('should never be sent'));
    _write('flutter_service_worker.js', utf8.encode('// sw'));
    _write('flutter_bootstrap.$_h2.js', utf8.encode('// bootstrap'));
    Config.init(dataDir: p.join(tmp.path, 'data'), programDir: prog, webDir: p.join(tmp.path, 'web'), env: {});
    bootstrap.initAll(backup: false);
    app = server.createApp();
  });

  tearDownAll(() {
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  group('index.html 과 주소 규칙', () {
    test('켜짐: web/index.html 이 있으면', () => expect(sw.enabled, isTrue));

    for (final path in ['/', '/board', '/board?mode=awards', '/net-test', '/index.html']) {
      test('GET $path → index.html (no-cache, CSP)', () async {
        final r = await Client().get(path);
        expect(r.statusCode, 200);
        expect(r.headers['content-type'], startsWith('text/html'));
        expect(r.headers['cache-control'], 'no-cache');
        expect(utf8.decode(await bodyOf(r)), _indexHtml);
      });
    }

    for (final (from, to) in [
      ('/map', '/#/map'),
      ('/map?welcome=1', '/#/map?welcome=1'),
      ('/join', '/#/join'),
      ('/login?next=/t/GAME01', '/#/login?next=/t/GAME01'),
      ('/shop', '/#/shop'),
      ('/ranking', '/#/ranking'),
      ('/me', '/#/me'),
      ('/setup', '/#/setup'),
      ('/setup?scan=GAME01', '/#/setup?scan=GAME01'),
      ('/play/g_catch_gifts?preview=1&difficulty=lv3', '/#/play/g_catch_gifts?preview=1&difficulty=lv3'),
    ]) {
      test('옛 화면 주소 $from → 302 $to', () async {
        final r = await Client().get(from);
        expect(r.statusCode, 302);
        expect(r.headers['location'], to);
      });
    }

    test('API·관리자·게임 리소스 경로는 그대로', () async {
      final r = await Client().get('/api/ping');
      expect(r.statusCode, 200);
      expect(r.headers['cache-control'], 'no-store');
      expect((await Client().get('/admin')).statusCode, isNot(302));
      expect((await Client().get('/games/catch_gifts/manifest.json')).statusCode, 200);
    });

    test('없는 파일 → 404 (index.html 로 대신하지 않음), POST 없는 경로 → 404', () async {
      expect((await Client().get('/main.dart.0000000000000000.js')).statusCode, 404);
      expect((await Client().get('/nope')).statusCode, 404);
      expect((await Client().get('/../pubspec.yaml')).statusCode, 404);
      expect((await Client().post('/api/nope', {})).statusCode, 404);
    });
  });

  group('/t/<코드> (실제 태그)', () {
    test('없는 태그 → /#/msg 안내', () async {
      final r = await Client().get('/t/NOSUCH');
      expect(r.statusCode, 302);
      final loc = r.headers['location']!;
      expect(loc, startsWith('/#/msg?'));
      final q = Uri.parse(loc.substring(2)).queryParameters;
      expect(q['title'], '등록되지 않은 태그예요');
      expect(q['link'], '/map');
    });

    test('로그인 전 게임 태그 → /#/login?next=/t/CODE, 로그인 후 → /#/play/<id>', () async {
      final c = Client();
      var r = await c.get('/t/GAME01');
      expect(r.headers['location'], '/#/login?next=/t/GAME01');
      r = await c.post('/api/signup', {'name': '김산타', 'grade': '초3', 'pin': '4826'});
      expect(jsonDecode(utf8.decode(await bodyOf(r)))['ok'], isTrue, reason: '가입');
      r = await c.get('/t/GAME01');
      expect(r.statusCode, 302);
      expect(r.headers['location'], '/#/play/g_catch_gifts');
      r = await c.get('/t/SHOP');
      expect(r.headers['location'], '/#/shop');
      r = await c.get('/t/JOIN');
      expect(r.headers['location'], '/#/map?joined=1');
      expect((await Client().get('/t/JOIN')).headers['location'], '/#/join');
    });

    test('등록 도우미 휴대폰: /setup/<토큰> → 쿠키 + /#/setup, 태그 찍으면 /#/setup?scan=CODE', () async {
      final tok = tag_setup.newToken();
      final c = Client();
      var r = await c.get('/setup/$tok');
      expect(r.statusCode, 302);
      expect(r.headers['location'], '/#/setup');
      expect(c.cookies.keys, contains(tag_setup.cookieName));
      r = await c.get('/t/GAME02');
      expect(r.headers['location'], '/#/setup?scan=GAME02');
      r = await Client().get('/setup/@@bad');
      expect(r.headers['location'], startsWith('/#/msg?'));
      expect(Uri.parse(r.headers['location']!.substring(2)).queryParameters['link'], '/setup');
    });

    test('숨은 보물 태그 → /treasure/<코드>?new=1 → /#/treasure?state=new&…', () async {
      final adm = Client();
      db.setSetting('admin_pw_hash', security.hashSecret('teacher123', 1000)); // (최초 설정은 서버 컴퓨터에서만 → 직접)
      db.setSetting('admin_pw_ver', 1);
      await adm.post('/api/admin/login', {'password': 'teacher123'});
      var r = await adm.post('/api/admin/treasures',
          {'code': 'TRTEST', 'name': '반짝 종', 'emoji': '🔔', 'bonus_coins': 20, 'found_msg': '찾았다!', 'hint': '트리 아래', 'show_hint': true});
      final body = utf8.decode(await bodyOf(r));
      expect(jsonDecode(body)['ok'], isTrue, reason: body);
      final c = Client();
      await c.post('/api/signup', {'name': '박루돌', 'grade': '초4', 'pin': '4826'});
      r = await c.get('/t/TRTEST');
      expect(r.headers['location'], '/treasure/TRTEST?new=1');
      r = await c.get('/treasure/TRTEST?new=1');
      expect(r.statusCode, 302);
      final loc = r.headers['location']!;
      expect(loc, startsWith('/#/treasure?'));
      final q = Uri.parse(loc.substring(2)).queryParameters;
      expect(q['state'], 'new');
      expect(q['emoji'], '🔔');
      expect(q['sub'], '찾았다!');
      expect(q['progress'], contains('1/'));
    });

    test('로그인 카드 QR(/l/<토큰>) 잘못됨 → /#/msg', () async {
      final r = await Client().get('/l/badtoken');
      expect(r.statusCode, 302);
      expect(r.headers['location'], startsWith('/#/msg?'));
    });
  });

  group('캐시·압축', () {
    test('해시 이름 + br 허용 → .br, immutable, Vary', () async {
      final r = await Client().get('/main.dart.$_h1.js', headers: {'accept-encoding': 'gzip, deflate, br'});
      expect(r.statusCode, 200);
      expect(r.headers['content-encoding'], 'br');
      expect(r.headers['cache-control'], 'public, max-age=31536000, immutable');
      expect(r.headers['vary'], 'Accept-Encoding');
      expect(r.headers['content-type'], startsWith('text/javascript'));
      expect(utf8.decode(await bodyOf(r)), 'BROTLI-BYTES');
      expect(r.headers['content-length'], '12');
    });

    test('gzip 만 → .gz, 아무것도 없음 → 원본, br;q=0 → gzip', () async {
      var r = await Client().get('/main.dart.$_h1.js', headers: {'accept-encoding': 'gzip'});
      expect(r.headers['content-encoding'], 'gzip');
      expect(utf8.decode(gzip.decode(await bodyOf(r))), startsWith('console.log'));
      r = await Client().get('/main.dart.$_h1.js');
      expect(r.headers['content-encoding'], isNull);
      expect(r.headers['vary'], 'Accept-Encoding');
      expect(utf8.decode(await bodyOf(r)), startsWith('console.log'));
      r = await Client().get('/main.dart.$_h1.js', headers: {'accept-encoding': 'br;q=0, gzip;q=0.8'});
      expect(r.headers['content-encoding'], 'gzip');
      r = await Client().get('/main.dart.$_h1.js', headers: {'accept-encoding': 'identity'});
      expect(r.headers['content-encoding'], isNull);
    });

    test('해시 폴더(canvaskit.<h>/) 의 wasm: application/wasm + br + immutable', () async {
      final r = await Client().get('/canvaskit.$_h2/canvaskit.wasm', headers: {'accept-encoding': 'br'});
      expect(r.headers['content-type'], 'application/wasm');
      expect(r.headers['content-encoding'], 'br');
      expect(r.headers['cache-control'], contains('immutable'));
      final a = await Client().get('/res.$_h1/assets/FontManifest.json');
      expect(a.headers['cache-control'], contains('immutable'));
    });

    test('그림은 압축본이 있어도 압축하지 않음', () async {
      final r = await Client().get('/favicon.$_h1.png', headers: {'accept-encoding': 'gzip, br'});
      expect(r.headers['content-encoding'], isNull);
      expect(r.headers['vary'], isNull);
      expect(r.headers['content-type'], 'image/png');
      expect((await bodyOf(r)).length, 2000);
    });

    test('해시 없는 이름 → no-cache', () async {
      final r = await Client().get('/flutter_service_worker.js');
      expect(r.headers['cache-control'], 'no-cache');
    });

    test('ETag → 304 (인코딩마다 다른 ETag), HEAD 는 본문 없음', () async {
      final r = await Client().get('/main.dart.$_h1.js', headers: {'accept-encoding': 'gzip'});
      final etag = r.headers['etag']!;
      final r2 = await Client().get('/main.dart.$_h1.js', headers: {'accept-encoding': 'gzip', 'if-none-match': etag});
      expect(r2.statusCode, 304);
      final r3 = await Client().get('/main.dart.$_h1.js', headers: {'accept-encoding': 'br', 'if-none-match': etag});
      expect(r3.statusCode, 200, reason: 'br 본문은 gzip ETag 와 다르다');
      final h = await Client().get('/main.dart.$_h1.js', method: 'HEAD', headers: {'accept-encoding': 'br'});
      expect(h.statusCode, 200);
      expect(await bodyOf(h), isEmpty);
    });

    test('Accept-Encoding 해석', () {
      expect(sw.acceptedEncodings('gzip, deflate, br, zstd'), ['br', 'gzip']);
      expect(sw.acceptedEncodings('*'), ['br', 'gzip']);
      expect(sw.acceptedEncodings('br;q=0,*;q=0.1'), ['gzip']);
      expect(sw.acceptedEncodings(null), isEmpty);
    });

    test('해시 이름 판별', () {
      expect(sw.cacheControlFor('main.dart.$_h1.js'), contains('immutable'));
      expect(sw.cacheControlFor('main.dart.js_12.part.$_h1.js'), contains('immutable'));
      expect(sw.cacheControlFor('canvaskit.$_h2/chromium/canvaskit.js'), contains('immutable'));
      expect(sw.cacheControlFor('main.dart.js'), 'no-cache');
      expect(sw.cacheControlFor('main.dart.js_12.part.js'), 'no-cache');
      expect(sw.cacheControlFor('index.html'), 'no-cache');
    });
  });

  group('보안 헤더·CSP', () {
    test('index.html: 같은 출처만, wasm-unsafe-eval, 인라인 스크립트는 해시로', () async {
      final r = await Client().get('/');
      final csp = r.headers['content-security-policy']!;
      expect(csp, contains("default-src 'self'"));
      expect(csp, contains("'wasm-unsafe-eval'"));
      expect(csp, contains("worker-src 'self' blob:"));
      expect(csp, contains("object-src 'none'"));
      expect(csp, isNot(contains("'unsafe-eval'")));
      expect(csp, isNot(contains('http')), reason: '외부 출처 없음');
      expect(csp, isNot(contains('*')));
      expect(RegExp(r"script-src [^;]*'sha256-[A-Za-z0-9+/=]+'").hasMatch(csp), isTrue);
      expect(RegExp(r"script-src [^;]*'unsafe-inline'").hasMatch(csp), isFalse);
      expect(r.headers['x-content-type-options'], 'nosniff');
      expect(r.headers['x-frame-options'], 'SAMEORIGIN');
      expect(r.headers['referrer-policy'], 'same-origin');
    });

    test('정적 파일에도 nosniff', () async {
      final r = await Client().get('/main.dart.$_h1.js');
      expect(r.headers['x-content-type-options'], 'nosniff');
    });
  });

  group('web/ 이 없으면 예전 HTML 화면 (legacy 와 같음)', () {
    test('toHashLocation', () {
      expect(sw.toHashLocation('/play/g1'), '/#/play/g1');
      expect(sw.toHashLocation('/teacher?tab=cards'), '/teacher?tab=cards');
      expect(sw.toHashLocation('/treasure/X?new=1'), '/treasure/X?new=1');
      expect(sw.toHashLocation('http://x/map'), 'http://x/map');
      expect(sw.toHashLocation('/'), '/');
      expect(sw.toHashLocation('/board'), '/board');
    });

    test('꺼짐: /map → /login?next=/map, 없는 태그 → 안내 HTML 404', () async {
      sw.debugForceEnabled(false);
      addTearDown(() => sw.debugForceEnabled(null));
      final legacyApp = server.createApp();
      final r = await legacyApp.call(shelf.Request('GET', Uri.parse('http://127.0.0.1:8080/map')));
      expect(r.statusCode, 302);
      expect(r.headers['location'], '/login?next=/map');
      final t = await legacyApp.call(shelf.Request('GET', Uri.parse('http://127.0.0.1:8080/t/NOSUCH')));
      expect(t.statusCode, 404);
      expect(t.headers['content-type'], startsWith('text/html'));
    });
  });
}
