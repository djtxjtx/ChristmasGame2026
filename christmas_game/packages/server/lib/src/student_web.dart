/// 학생 웹(Flutter Web 빌드) 내려 주기 — apps/student_web/ROUTES.md 의 서버 규칙.
///
/// 프로그램 폴더의 `web/`(또는 `--web-dir`, `CG_WEB_DIR`)에 index.html 이 있으면 켜진다. 없으면 예전 HTML 학생 화면
/// (static/student, legacy 와 같음)을 그대로 쓴다 — legacy pytest(Dart 모드)는 web/ 이 없는 프로그램 폴더로 돈다.
///
/// 켜졌을 때:
///  * `GET /`, `/board`, `/board?mode=awards`, `/net-test` → index.html (주소 유지, 앱이 pathname 으로 화면을 고름)
///  * 옛 화면 주소 `/join` `/login` `/map` `/shop` `/ranking` `/me` `/setup` `/play/<id>` → 302 `/#<같은 경로와 쿼리>`
///  * 서버 응답의 302 Location 이 옛 화면 주소면 `/#` 를 붙인다 (`/t/<코드>`, `/l/<토큰>`, `/setup/<토큰>` …)
///  * 안내 HTML(message.html) 대신 302 `/#/msg?title=&body=&link=&link_text=` ([messageRedirect])
///  * 숨은 보물 화면(treasure.html) 대신 302 `/#/treasure?state=&emoji=&title=&sub=&note=&progress=` ([routeRedirect])
///  * 그 밖의 경로는 빌드 폴더의 파일 ([serveFile]): 이름에 내용 해시가 있으면(tool/fingerprint_web.py)
///    `public, max-age=31536000, immutable`, 아니면 `no-cache`(ETag 로 다시 확인). 미리 압축한 `.br`/`.gz` 가 있으면
///    Accept-Encoding 에 맞춰 보낸다(Vary: Accept-Encoding). 그림(png/jpg/webp/gif)·woff2 는 압축하지 않는다.
///  * 보안 헤더 + CSP: 같은 출처만. CanvasKit/skwasm 에 필요한 `'wasm-unsafe-eval'`, blob: 워커만 추가로 허용.
library;

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:shelf/shelf.dart' as shelf;

import 'config.dart';
import 'web.dart';

/// 해시가 들어간 이름: `main.dart.<16hex>.js`, `canvaskit.<16hex>/…`, `res.<16hex>/assets/…`
final RegExp hashedNameRe = RegExp(r'(^|/)[^/]*\.[0-9a-f]{16}(\.[^/]*)?(/|$)');

/// 앱이 그리는 옛 화면 주소 (302 `/#…` 로 바꾸는 대상)
const Set<String> appPages = {'/join', '/login', '/map', '/shop', '/ranking', '/me', '/setup'};

/// 주소를 그대로 두고 index.html 을 주는 주소
const Set<String> indexPaths = {'/', '/board', '/net-test'};

final RegExp _playRe = RegExp(r'^/play/[^/]+$');

bool isAppPage(String path) => appPages.contains(path) || _playRe.hasMatch(path);

bool? _forced;

/// 테스트용: 켜짐 여부를 강제로 정한다 (null = 폴더로 판단).
void debugForceEnabled(bool? v) => _forced = v;

/// 학생 웹이 켜졌는가 (web/index.html 존재 + CG_STUDENT_WEB != 0)
bool get enabled {
  if (_forced != null) return _forced!;
  final cfg = Config.instance;
  return cfg.studentWebAllowed && File(p.join(cfg.webDir, 'index.html')).existsSync();
}

/// 옛 화면 주소면 `/#<경로>?<쿼리>` 로, 아니면 그대로 (외부 주소·서버 주소는 손대지 않는다).
String toHashLocation(String location) {
  if (!location.startsWith('/') || location.startsWith('//') || location.startsWith('/#')) return location;
  final q = location.indexOf('?');
  final path = q < 0 ? location : location.substring(0, q);
  return isAppPage(path) ? '/#$location' : location;
}

String _enc(String v) => Uri.encodeComponent(v);

/// `/#/<route>?k=v&…` (값은 퍼센트 인코딩, 일반 텍스트 그대로)
String routeRedirect(String route, Map<String, Object?> params) {
  final q = params.entries.map((e) => '${e.key}=${_enc(e.value?.toString() ?? '')}').join('&');
  return '/#$route${q.isEmpty ? '' : '?$q'}';
}

/// message.html 대신: 302 `/#/msg?title=&body=&link=&link_text=`. link 는 `/` 로 시작하는 주소만(아니면 /map).
/// 옛 화면 주소는 해시 경로로(`/#` 없이, 앱 안 경로), `/teacher…` 같은 서버 주소는 그대로(앱이 전체 이동).
shelf.Response messageRedirect(String title, String body, {String link = '/map', String linkText = '미션 지도로 가기'}) {
  var l = (link.startsWith('/') && !link.startsWith('//')) ? link : '/map';
  final h = toHashLocation(l);
  if (h.startsWith('/#')) l = h.substring(2);
  return _noStore(redirect(routeRedirect('/msg', {'title': title, 'body': body, 'link': l, 'link_text': linkText})));
}

shelf.Response _noStore(shelf.Response r) => r.change(headers: {'cache-control': 'no-store'});

// ---------------------------------------------------------------- 보안 헤더 / CSP

String? _cspCacheKey;
String _cspCache = '';

/// index.html 의 인라인 <script> 마다 'sha256-…' 를 넣은 CSP. 외부 출처는 하나도 허용하지 않는다.
String cspFor(String indexHtml) {
  final key = '${indexHtml.length}:${indexHtml.hashCode}';
  if (key == _cspCacheKey) return _cspCache;
  final hashes = <String>[];
  for (final m in RegExp(r'<script(?![^>]*\bsrc=)[^>]*>([\s\S]*?)</script>', caseSensitive: false).allMatches(indexHtml)) {
    hashes.add("'sha256-${base64.encode(sha256.convert(utf8.encode(m.group(1)!)).bytes)}'");
  }
  final csp = [
    "default-src 'self'",
    // CanvasKit·skwasm·dart2wasm: WebAssembly 컴파일만 허용('unsafe-eval' 아님). 인라인 스크립트는 해시로만.
    "script-src 'self' 'wasm-unsafe-eval' ${hashes.join(' ')}".trim(),
    "worker-src 'self' blob:",
    // Flutter 엔진은 DOM 요소에 style 속성과 <style> 을 넣는다
    "style-src 'self' 'unsafe-inline'",
    "img-src 'self' data: blob:",
    "font-src 'self' data:",
    "connect-src 'self'",
    "media-src 'self' blob:",
    "object-src 'none'",
    "base-uri 'self'",
    "form-action 'self'",
    "frame-ancestors 'self'",
  ].join('; ');
  _cspCacheKey = key;
  _cspCache = csp;
  return csp;
}

// ---------------------------------------------------------------- 파일

const Map<String, String> _types = {
  '.html': 'text/html; charset=utf-8',
  '.js': 'text/javascript; charset=utf-8',
  '.mjs': 'text/javascript; charset=utf-8',
  '.json': 'application/json; charset=utf-8',
  '.wasm': 'application/wasm',
  '.css': 'text/css; charset=utf-8',
  '.png': 'image/png',
  '.jpg': 'image/jpeg',
  '.jpeg': 'image/jpeg',
  '.webp': 'image/webp',
  '.gif': 'image/gif',
  '.svg': 'image/svg+xml',
  '.ico': 'image/vnd.microsoft.icon',
  '.otf': 'font/otf',
  '.ttf': 'font/ttf',
  '.woff': 'font/woff',
  '.woff2': 'font/woff2',
  '.bin': 'application/octet-stream',
  '.frag': 'application/octet-stream',
  '.txt': 'text/plain; charset=utf-8',
  '.mp4': 'video/mp4',
  '.webm': 'video/webm',
};

/// 이미 압축된 형식: .gz/.br 를 찾지도 보내지도 않는다.
const Set<String> incompressibleExt = {'.png', '.jpg', '.jpeg', '.webp', '.gif', '.woff2', '.mp4', '.webm', '.mp3', '.ogg', '.zip', '.gz', '.br'};

String contentTypeOf(String path) {
  final ext = p.extension(path).toLowerCase();
  if (ext.isEmpty && p.basename(path) == 'NOTICES') return 'text/plain; charset=utf-8';
  return _types[ext] ?? 'application/octet-stream';
}

String cacheControlFor(String relPath) {
  if (relPath == 'index.html') return 'no-cache';
  return hashedNameRe.hasMatch(relPath) ? 'public, max-age=31536000, immutable' : 'no-cache';
}

/// Accept-Encoding 에서 받을 수 있는 인코딩 (q=0 제외). 순서: br → gzip.
List<String> acceptedEncodings(String? header) {
  if (header == null || header.trim().isEmpty) return const [];
  final ok = <String, double>{};
  for (final part in header.split(',')) {
    final bits = part.trim().split(';');
    final name = bits.first.trim().toLowerCase();
    var q = 1.0;
    for (final b in bits.skip(1)) {
      final kv = b.trim().split('=');
      if (kv.length == 2 && kv[0].trim() == 'q') q = double.tryParse(kv[1].trim()) ?? 0;
    }
    ok[name] = q;
  }
  double qOf(String n) => ok[n] ?? (ok['*'] ?? 0);
  return [
    if (qOf('br') > 0) 'br',
    if (qOf('gzip') > 0) 'gzip',
  ];
}

/// 빌드 폴더의 파일 보내기. 없으면 null (→ 404).
shelf.Response? serveFile(Req req, String relPath, {Map<String, Object>? extraHeaders}) {
  final dir = Config.instance.webDir;
  if (relPath.isEmpty || relPath.endsWith('/')) return null;
  final full = safeJoin(dir, relPath);
  if (full == null) return null;
  final f = File(full);
  if (!f.existsSync()) return null;
  final ext = p.extension(relPath).toLowerCase();
  final compressible = !incompressibleExt.contains(ext);
  var file = f;
  String? enc;
  if (compressible) {
    for (final e in acceptedEncodings(req.header('accept-encoding'))) {
      final cand = File('$full${e == 'br' ? '.br' : '.gz'}');
      if (cand.existsSync()) {
        file = cand;
        enc = e;
        break;
      }
    }
  }
  final stat = file.statSync();
  final etag = '"${stat.modified.microsecondsSinceEpoch.toRadixString(16)}-${stat.size.toRadixString(16)}${enc == null ? '' : '-$enc'}"';
  final headers = <String, Object>{
    'content-type': contentTypeOf(relPath),
    'cache-control': cacheControlFor(relPath),
    'last-modified': httpDate(stat.modified),
    'etag': etag,
    'content-length': '${stat.size}',
    if (compressible) 'vary': 'Accept-Encoding',
    'content-encoding': ?enc,
    ...?extraHeaders,
  };
  final inm = req.header('if-none-match');
  if (inm != null && inm.split(',').map((s) => s.trim()).contains(etag)) {
    headers.remove('content-length');
    return shelf.Response(304, headers: headers);
  }
  return shelf.Response.ok(file.openRead(), headers: headers);
}

shelf.Response _index(Req req) {
  final full = p.join(Config.instance.webDir, 'index.html');
  final html = File(full).readAsStringSync();
  return serveFile(req, 'index.html', extraHeaders: {'content-security-policy': cspFor(html)}) ?? httpError(404);
}

// ---------------------------------------------------------------- 등록

/// server.register 맨 앞에서 부른다(같은 경로의 예전 HTML 화면 규칙보다 먼저 맞도록). 꺼져 있으면 아무것도 안 한다.
void register(App app) {
  if (!enabled) return;

  for (final path in indexPaths) {
    app.get(path, _index);
  }
  shelf.Response toHash(Req req) {
    final q = req.raw.requestedUri.query;
    return _noStore(redirect('/#${req.path}${q.isEmpty ? '' : '?$q'}'));
  }

  for (final path in appPages) {
    app.get(path, toHash);
  }
  app.get('/play/<game_id>', toHash);

  // 서버 응답의 302 → 옛 화면 주소면 해시 화면으로 (태그·로그인 QR·도우미 QR 등)
  app.afterRequest((req, resp) {
    if (resp.statusCode < 300 || resp.statusCode >= 400) return resp;
    final loc = resp.headers['location'];
    if (loc == null) return resp;
    final nl = toHashLocation(loc);
    return nl == loc ? resp : resp.change(headers: {'location': nl});
  });

  // 빌드 파일 (다른 규칙에 맞지 않는 GET/HEAD 만)
  app.fallback = (req) {
    final rel = req.path.startsWith('/') ? req.path.substring(1) : req.path;
    if (rel == 'index.html') return _index(req);
    return serveFile(req, rel, extraHeaders: rel.endsWith('.html') ? {'content-security-policy': cspFor(File(p.join(Config.instance.webDir, 'index.html')).readAsStringSync())} : null);
  };
}
