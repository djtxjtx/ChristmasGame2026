/// 작은 웹 프레임워크 (Flask 동작을 흉내 냄) — 라우팅, 요청 본문 파싱, 세션 쿠키, 공통 응답.
///
/// 사용법 (각 기능 모듈):
/// ```dart
/// void register(App app) {
///   app.get('/api/thing', (req) => ok({'x': 1}));
///   app.post('/api/admin/thing/<int:id>', adminRequired((req) { ... }));
/// }
/// ```
/// - 경로 변수: `<name>`(슬래시 제외), `<int:name>`(숫자), `<path:name>`(슬래시 포함). [Req.params] 로 읽는다.
/// - 같은 경로에 여러 규칙이 맞으면 Werkzeug 처럼 '고정 글자 많은 규칙'이 먼저다(예: /tags/new 가 /tags/<code> 보다 먼저).
/// - 경로는 맞는데 메서드가 다르면 405.
/// - 본문은 핸들러 호출 전에 모두 읽어 둔다 → 핸들러는 동기 함수여도 된다([Req.body], [Req.form], [Req.files]).
/// - 응답 후처리(Flask after_request)는 [App.afterRequest] 로 등록한다.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cg_core/cg_core.dart';
import 'package:crypto/crypto.dart';
import 'package:mime/mime.dart';
import 'package:path/path.dart' as p;
import 'package:shelf/shelf.dart' as shelf;

import 'clock.dart';
import 'config.dart';

typedef Handler = FutureOr<shelf.Response> Function(Req req);
typedef AfterHook = FutureOr<shelf.Response> Function(Req req, shelf.Response resp);

/// Flask MAX_CONTENT_LENGTH
const int maxContentLength = 64 * 1024 * 1024;

/// 테스트 훅 전용 헤더: Flask 테스트 클라이언트의 environ_base["REMOTE_ADDR"] 흉내 (CG_TEST_HOOKS=1 일 때만 인정).
const String testRemoteAddrHeader = 'x-cg-test-remote-addr';

/// Flask abort(status) 에 해당.
class HttpAbort implements Exception {
  final int status;
  HttpAbort(this.status);
}

class UploadedFile {
  final String filename;
  final String? contentType;
  final Uint8List bytes;
  UploadedFile(this.filename, this.contentType, this.bytes);
}

// ---------------------------------------------------------------- 세션 (Flask session 흉내)

const String sessionCookieName = 'xmas_session';
const int sessionLifetimeSec = 3 * 24 * 3600;

/// 서명된 쿠키 세션. 값 형식: base64url(JSON) + "." + base64url(HMAC-SHA256).
/// Flask 쿠키와 형식이 달라 Python ↔ Dart 서버를 바꾸면 학생·관리자는 다시 로그인해야 한다.
class Session {
  final Map<String, Object?> _data;
  bool modified = false;
  Session(this._data);

  Object? operator [](String k) => _data[k];
  void operator []=(String k, Object? v) {
    _data[k] = v;
    modified = true;
  }

  Object? pop(String k) {
    if (_data.containsKey(k)) modified = true;
    return _data.remove(k);
  }

  bool get permanent => _data['_permanent'] == true;
  set permanent(bool v) {
    if (v) {
      this['_permanent'] = true;
    } else {
      pop('_permanent');
    }
  }

  bool get isEmpty => _data.isEmpty;
  Map<String, Object?> get data => _data;
}

String? _sessionKey;

/// 세션 서명 키 (Python 과 같이 settings.secret_key 를 쓴다). 앱 생성 때 한 번 설정.
void setSessionKey(String key) => _sessionKey = key;

String _b64(List<int> b) => base64Url.encode(b).replaceAll('=', '');

String encodeSession(Map<String, Object?> data, {double? issuedAt}) {
  final payload = utf8.encode(jsonEncode({'d': data, 't': (issuedAt ?? wallNow()).floor()}));
  final sig = Hmac(sha256, utf8.encode(_sessionKey ?? '')).convert(payload).bytes;
  return '${_b64(payload)}.${_b64(sig)}';
}

Map<String, Object?>? decodeSession(String? cookie) {
  if (cookie == null || cookie.isEmpty || _sessionKey == null) return null;
  final i = cookie.indexOf('.');
  if (i <= 0) return null;
  try {
    final payload = base64Url.decode(base64Url.normalize(cookie.substring(0, i)));
    final sig = base64Url.decode(base64Url.normalize(cookie.substring(i + 1)));
    final expect = Hmac(sha256, utf8.encode(_sessionKey!)).convert(payload).bytes;
    if (sig.length != expect.length) return null;
    var diff = 0;
    for (var k = 0; k < sig.length; k++) {
      diff |= sig[k] ^ expect[k];
    }
    if (diff != 0) return null;
    final obj = jsonDecode(utf8.decode(payload));
    if (obj is! Map) return null;
    final t = obj['t'];
    if (t is! num || wallNow() - t > sessionLifetimeSec) return null; // Flask: 3일 지나면 무효
    final d = obj['d'];
    return d is Map ? Map<String, Object?>.from(d) : null;
  } catch (_) {
    return null;
  }
}

const _days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

String httpDate(DateTime t) {
  final u = t.toUtc();
  String two(int v) => v.toString().padLeft(2, '0');
  return '${_days[u.weekday - 1]}, ${two(u.day)} ${_months[u.month - 1]} ${u.year} ${two(u.hour)}:${two(u.minute)}:${two(u.second)} GMT';
}

/// Set-Cookie 값 만들기. [maxAge] 가 0 이면 삭제.
String setCookieHeader(String name, String value, {int? maxAge, bool httpOnly = true, String sameSite = 'Lax', String path = '/'}) {
  final sb = StringBuffer('$name=$value');
  if (maxAge != null) {
    final exp = maxAge <= 0 ? DateTime.fromMillisecondsSinceEpoch(0, isUtc: true) : DateTime.now().add(Duration(seconds: maxAge));
    sb.write('; Expires=${httpDate(exp)}; Max-Age=$maxAge');
  }
  if (httpOnly) sb.write('; HttpOnly');
  sb.write('; Path=$path');
  if (sameSite.isNotEmpty) sb.write('; SameSite=$sameSite');
  return sb.toString();
}

// ---------------------------------------------------------------- 요청

class Req {
  final shelf.Request raw;
  final Uint8List bodyBytes;
  final String remoteAddr;
  final Session session;
  Map<String, String> params = const {};
  final Map<String, List<String>> _query;
  Map<String, String> form = {};
  Map<String, UploadedFile> files = {};
  Object? _json;
  bool _jsonParsed = false;

  /// 핸들러끼리 요청 단위 값을 나눌 때 쓴다(예: 응답 후처리에 넘길 값).
  final Map<String, Object?> extras = {};

  Req(this.raw, this.bodyBytes, this.remoteAddr, this.session) : _query = raw.url.queryParametersAll;

  String get method => raw.method;

  /// 디코드된 경로 (Flask request.path).
  String get path => Uri.decodeComponent(raw.requestedUri.path);

  /// Flask request.host (Host 헤더, 포트 포함).
  String get host => raw.headers['host'] ?? '${raw.requestedUri.host}:${raw.requestedUri.port}';

  String? header(String name) => raw.headers[name.toLowerCase()];

  /// request.args.get(k)
  String? arg(String k) {
    final v = _query[k];
    return (v == null || v.isEmpty) ? null : v.first;
  }

  Map<String, List<String>> get args => _query;

  String? cookie(String name) {
    final h = raw.headers['cookie'];
    if (h == null) return null;
    for (final part in h.split(';')) {
      final i = part.indexOf('=');
      if (i < 0) continue;
      if (part.substring(0, i).trim() == name) {
        var v = part.substring(i + 1).trim();
        if (v.length >= 2 && v.startsWith('"') && v.endsWith('"')) v = v.substring(1, v.length - 1);
        return v;
      }
    }
    return null;
  }

  String get mimetype => (raw.headers['content-type'] ?? '').split(';').first.trim().toLowerCase();

  bool get isJson => mimetype == 'application/json' || (mimetype.startsWith('application/') && mimetype.endsWith('+json'));

  /// request.get_json(silent=True)
  Object? get json {
    if (!_jsonParsed) {
      _jsonParsed = true;
      if (isJson && bodyBytes.isNotEmpty) {
        try {
          _json = jsonDecode(utf8.decode(bodyBytes));
        } catch (_) {
          _json = null;
        }
      }
    }
    return _json;
  }

  /// Python server.body(): `request.get_json(silent=True) or {}` (dict 가 아니면 빈 dict).
  Map<String, Object?> body() {
    final j = json;
    if (j is Map) return Map<String, Object?>.from(j);
    return <String, Object?>{};
  }
}

// ---------------------------------------------------------------- 응답 도우미

const _jsonType = 'application/json';

/// Flask jsonify: 키 정렬, 간결한 구분자, 줄바꿈으로 끝남.
shelf.Response jsonResponse(Object? data, {int status = 200, Map<String, Object>? headers}) {
  return shelf.Response(status,
      body: '${pyDumps(data, compact: true, sortKeys: true)}\n', headers: {'content-type': _jsonType, ...?headers});
}

/// Python server.err(msg, status, **extra)
shelf.Response err(String msg, [int status = 400, Map<String, Object?> extra = const {}]) =>
    jsonResponse({'ok': false, 'error': msg, ...extra}, status: status);

/// admin_api.ok(**kw)
shelf.Response ok([Map<String, Object?> kw = const {}]) => jsonResponse({'ok': true, ...kw});

shelf.Response htmlResponse(String text, {int status = 200, Map<String, Object>? headers}) =>
    shelf.Response(status, body: text, headers: {'content-type': 'text/html; charset=utf-8', ...?headers});

shelf.Response textResponse(String text, String contentType, {int status = 200, Map<String, Object>? headers}) =>
    shelf.Response(status, body: text, headers: {'content-type': contentType, ...?headers});

/// Flask redirect(location) — 302, 상대 주소 그대로.
shelf.Response redirect(String location) {
  final esc = htmlEscape(location);
  return shelf.Response(302,
      body: '<!doctype html>\n<html lang=en>\n<title>Redirecting...</title>\n<h1>Redirecting...</h1>\n'
          '<p>You should be redirected automatically to the target URL: <a href="$esc">$esc</a>. If not, click the link.\n',
      headers: {'location': location, 'content-type': 'text/html; charset=utf-8'});
}

const Map<int, (String, String)> _httpErrors = {
  400: ('Bad Request', 'The browser (or proxy) sent a request that this server could not understand.'),
  401: ('Unauthorized', "The server could not verify that you are authorized to access the URL requested. You either supplied the wrong credentials (e.g. a bad password), or your browser doesn't understand how to supply the credentials required."),
  403: ('Forbidden', "You don't have the permission to access the requested resource. It is either read-protected or not readable by the server."),
  404: ('Not Found', 'The requested URL was not found on the server. If you entered the URL manually please check your spelling and try again.'),
  405: ('Method Not Allowed', 'The method is not allowed for the requested URL.'),
  413: ('Request Entity Too Large', 'The data value transmitted exceeds the capacity limit.'),
  500: ('Internal Server Error', 'The server encountered an internal error and was unable to complete your request. Either the server is overloaded or there is an error in the application.'),
};

/// Werkzeug 기본 오류 페이지.
shelf.Response httpError(int status, {Map<String, Object>? headers}) {
  final (title, desc) = _httpErrors[status] ?? ('Error', '');
  return htmlResponse('<!doctype html>\n<html lang=en>\n<title>$status $title</title>\n<h1>$title</h1>\n<p>$desc</p>\n',
      status: status, headers: headers);
}

/// Flask send_file / send_from_directory 의 캐시 규칙: max_age>0 → public, max-age / 0 → no-cache.
Map<String, Object> cacheHeaders(int? maxAge) {
  if (maxAge == null) return {'cache-control': 'no-cache'};
  final expires = httpDate(DateTime.now().add(Duration(seconds: maxAge)));
  if (maxAge > 0) return {'cache-control': 'public, max-age=$maxAge', 'expires': expires};
  return {'cache-control': 'no-cache, max-age=0', 'expires': expires};
}

String guessMimetype(String path) {
  final ext = p.extension(path).toLowerCase();
  const known = {
    '.js': 'text/javascript',
    '.mjs': 'text/javascript',
    '.css': 'text/css',
    '.html': 'text/html',
    '.htm': 'text/html',
    '.json': 'application/json',
    '.txt': 'text/plain',
    '.csv': 'text/csv',
    '.png': 'image/png',
    '.jpg': 'image/jpeg',
    '.jpeg': 'image/jpeg',
    '.gif': 'image/gif',
    '.webp': 'image/webp',
    '.svg': 'image/svg+xml',
    '.ico': 'image/vnd.microsoft.icon',
    '.mp4': 'video/mp4',
    '.webm': 'video/webm',
    '.mp3': 'audio/mpeg',
    '.ogg': 'audio/ogg',
    '.wav': 'audio/x-wav',
    '.woff': 'font/woff',
    '.woff2': 'font/woff2',
    '.wasm': 'application/wasm',
    '.zip': 'application/zip',
  };
  final m = known[ext] ?? lookupMimeType(path) ?? 'application/octet-stream';
  return m.startsWith('text/') || m == 'application/json' || m == 'application/javascript' ? '$m; charset=utf-8' : m;
}

/// 파일 보내기 (Flask send_file(path, max_age=...)). Range·조건부 요청(304) 지원.
shelf.Response sendFile(Req req, String path, {int? maxAge, String? mimetype, bool asAttachment = false, String? downloadName}) {
  final f = File(path);
  if (!f.existsSync()) return httpError(404);
  final stat = f.statSync();
  final size = stat.size;
  final mtime = stat.modified;
  final etag = '"${mtime.microsecondsSinceEpoch.toRadixString(16)}-${size.toRadixString(16)}"';
  final headers = <String, Object>{
    'content-type': mimetype ?? guessMimetype(path),
    'last-modified': httpDate(mtime),
    'etag': etag,
    'accept-ranges': 'bytes',
    ...cacheHeaders(maxAge),
  };
  if (asAttachment) {
    headers['content-disposition'] = 'attachment; filename=${downloadName ?? p.basename(path)}';
  }
  final inm = req.header('if-none-match');
  if (inm != null && inm.split(',').map((s) => s.trim()).contains(etag)) {
    return shelf.Response(304, headers: headers);
  }
  final range = req.header('range');
  if (range != null) {
    final m = RegExp(r'^bytes=(\d*)-(\d*)$').firstMatch(range.trim());
    if (m != null && (m.group(1)!.isNotEmpty || m.group(2)!.isNotEmpty)) {
      int start, end;
      if (m.group(1)!.isEmpty) {
        final n = int.parse(m.group(2)!);
        start = size - n < 0 ? 0 : size - n;
        end = size - 1;
      } else {
        start = int.parse(m.group(1)!);
        end = m.group(2)!.isEmpty ? size - 1 : int.parse(m.group(2)!);
        if (end >= size) end = size - 1;
      }
      if (start >= size || start > end) {
        return shelf.Response(416, headers: {...headers, 'content-range': 'bytes */$size'});
      }
      return shelf.Response(206,
          body: f.openRead(start, end + 1),
          headers: {...headers, 'content-range': 'bytes $start-$end/$size', 'content-length': '${end - start + 1}'});
    }
  }
  return shelf.Response.ok(f.openRead(), headers: {...headers, 'content-length': '$size'});
}

/// 메모리의 바이트 보내기 (send_file(BytesIO, ...)).
shelf.Response sendBytes(List<int> bytes, String mimetype, {int? maxAge, bool asAttachment = false, String? downloadName}) {
  final headers = <String, Object>{'content-type': mimetype, ...cacheHeaders(maxAge)};
  if (asAttachment && downloadName != null) {
    headers['content-disposition'] = _contentDisposition(downloadName);
  }
  return shelf.Response.ok(bytes, headers: headers);
}

String _contentDisposition(String name) {
  final ascii = name.runes.every((r) => r < 128);
  if (ascii) return 'attachment; filename=$name';
  return "attachment; filename*=UTF-8''${Uri.encodeComponent(name)}";
}

/// send_from_directory(dir, name): 폴더 밖으로 나가지 못하게 막는다.
shelf.Response sendFromDirectory(Req req, String dir, String name, {int? maxAge}) {
  final full = safeJoin(dir, name);
  if (full == null || !File(full).existsSync()) return httpError(404);
  return sendFile(req, full, maxAge: maxAge);
}

/// werkzeug safe_join: dir 아래 경로만 허용.
String? safeJoin(String dir, String name) {
  if (name.isEmpty || p.isAbsolute(name) || name.contains('\\') || name.split('/').contains('..')) return null;
  final base = p.normalize(p.absolute(dir));
  final full = p.normalize(p.join(base, name));
  if (!p.isWithin(base, full)) return null;
  return full;
}

// ---------------------------------------------------------------- 라우터

class _Rule {
  final Set<String> methods;
  final String pattern;
  final RegExp re;
  final List<String> names;
  final List<String> types;
  final Handler handler;
  final List<int> weights;
  final int order;
  _Rule(this.methods, this.pattern, this.re, this.names, this.types, this.handler, this.weights, this.order);
}

class App {
  final List<_Rule> _rules = [];
  final List<AfterHook> _after = [];
  bool _sorted = false;

  /// 어떤 규칙에도 맞지 않는 GET/HEAD 요청을 맡는 처리기 (학생 웹 빌드 파일). null 을 돌려주면 404.
  FutureOr<shelf.Response?> Function(Req req)? fallback;

  /// Flask @app.route(pattern, methods=[...])
  void route(String pattern, Handler handler, {List<String> methods = const ['GET']}) {
    final names = <String>[];
    final types = <String>[];
    final weights = <int>[];
    final sb = StringBuffer('^');
    final tokenRe = RegExp(r'<(?:(int|path|string):)?([A-Za-z_][A-Za-z0-9_]*)>');
    final segs = pattern.split('/');
    for (var si = 0; si < segs.length; si++) {
      if (si > 0) sb.write('/');
      final seg = segs[si];
      var last = 0;
      var dynamicW = 0;
      for (final m in tokenRe.allMatches(seg)) {
        sb.write(RegExp.escape(seg.substring(last, m.start)));
        final type = m.group(1) ?? 'string';
        names.add(m.group(2)!);
        types.add(type);
        switch (type) {
          case 'int':
            sb.write(r'(\d+)');
            dynamicW = 50;
          case 'path':
            sb.write(r'([^/].*?)');
            dynamicW = 200;
          default:
            sb.write(r'([^/]+)');
            dynamicW = 100;
        }
        last = m.end;
      }
      sb.write(RegExp.escape(seg.substring(last)));
      if (si > 0) weights.add(dynamicW);
    }
    sb.write(r'$');
    final ms = {...methods.map((m) => m.toUpperCase())};
    if (ms.contains('GET')) ms.add('HEAD');
    _rules.add(_Rule(ms, pattern, RegExp(sb.toString()), names, types, handler, weights, _rules.length));
    _sorted = false;
  }

  /// 등록된 규칙 목록 (Flask app.url_map.iter_rules() 대역 — 테스트 훅용): {rule, methods, arguments}
  List<Map<String, Object?>> ruleList() => [
        for (final r in _rules)
          {'rule': r.pattern, 'methods': ([...r.methods, 'OPTIONS']..sort()), 'arguments': r.names}
      ];

  void get(String pattern, Handler h) => route(pattern, h);
  void post(String pattern, Handler h) => route(pattern, h, methods: const ['POST']);

  /// Flask @app.after_request — 등록 순서의 역순으로 실행된다(Flask 와 같음).
  void afterRequest(AfterHook hook) => _after.add(hook);

  void _sort() {
    if (_sorted) return;
    _rules.sort((a, b) {
      final n = a.weights.length < b.weights.length ? a.weights.length : b.weights.length;
      for (var i = 0; i < n; i++) {
        if (a.weights[i] != b.weights[i]) return a.weights[i].compareTo(b.weights[i]);
      }
      if (a.weights.length != b.weights.length) return b.weights.length.compareTo(a.weights.length);
      return a.order.compareTo(b.order);
    });
    _sorted = true;
  }

  /// shelf 핸들러.
  Future<shelf.Response> call(shelf.Request request) async {
    final Uint8List bytes;
    try {
      bytes = await _readBody(request);
    } on HttpAbort catch (e) {
      return httpError(e.status);
    }
    final cfg = Config.instance;
    var remote = _remoteAddr(request);
    if (cfg.testHooks) {
      final fake = request.headers[testRemoteAddrHeader];
      if (fake != null && fake.isNotEmpty) remote = fake;
    }
    final sessData = decodeSession(_cookieOf(request, sessionCookieName));
    final hadCookie = sessData != null;
    final req = Req(request, bytes, remote, Session(sessData ?? {}));
    shelf.Response resp;
    try {
      await _parseForm(req);
      resp = await _dispatch(req);
    } on HttpAbort catch (e) {
      resp = httpError(e.status);
    } catch (e, st) {
      stderr.writeln('[error] ${request.method} ${request.requestedUri.path}: $e\n$st');
      resp = httpError(500);
    }
    for (final hook in _after.reversed) {
      try {
        resp = await hook(req, resp);
      } catch (e, st) {
        stderr.writeln('[after_request error] $e\n$st');
      }
    }
    resp = _saveSession(req, resp, hadCookie);
    if (request.method == 'HEAD') {
      resp = resp.change(body: const <int>[]);
    }
    return resp;
  }

  Future<shelf.Response> _dispatch(Req req) async {
    _sort();
    final path = req.path;
    var pathMatched = false;
    final allowed = <String>{};
    for (final r in _rules) {
      final m = r.re.firstMatch(path);
      if (m == null) continue;
      pathMatched = true;
      allowed.addAll(r.methods);
      if (!r.methods.contains(req.method)) continue;
      req.params = {for (var i = 0; i < r.names.length; i++) r.names[i]: m.group(i + 1)!};
      return await r.handler(req);
    }
    if (!pathMatched && fallback != null && (req.method == 'GET' || req.method == 'HEAD')) {
      final r = await fallback!(req);
      if (r != null) return r;
    }
    if (pathMatched) {
      if (req.method == 'OPTIONS') {
        return shelf.Response.ok('', headers: {'allow': ([...allowed, 'OPTIONS']..sort()).join(', ')});
      }
      return httpError(405, headers: {'allow': (allowed.toList()..sort()).join(', ')});
    }
    return httpError(404);
  }

  shelf.Response _saveSession(Req req, shelf.Response resp, bool hadCookie) {
    final s = req.session;
    String? cookie;
    if (s.isEmpty) {
      if (s.modified && hadCookie) cookie = setCookieHeader(sessionCookieName, '', maxAge: 0);
    } else if (s.modified || s.permanent) {
      // Flask SESSION_REFRESH_EACH_REQUEST: 영구 세션은 매 요청마다 쿠키를 다시 보낸다.
      cookie = setCookieHeader(sessionCookieName, encodeSession(s.data), maxAge: s.permanent ? sessionLifetimeSec : null);
    }
    if (cookie == null) return resp;
    final existing = resp.headersAll['set-cookie'] ?? const <String>[];
    return resp.change(headers: {
      'set-cookie': [...existing, cookie],
      'vary': 'Cookie',
    });
  }
}

String? _cookieOf(shelf.Request r, String name) {
    final h = r.headers['cookie'];
    if (h == null) return null;
    for (final part in h.split(';')) {
      final i = part.indexOf('=');
      if (i < 0) continue;
      if (part.substring(0, i).trim() == name) return part.substring(i + 1).trim();
    }
    return null;
}

String _remoteAddr(shelf.Request r) {
  final info = r.context['shelf.io.connection_info'];
  if (info is HttpConnectionInfo) return info.remoteAddress.address;
  return '';
}

Future<Uint8List> _readBody(shelf.Request r) async {
  final len = r.contentLength;
  if (len != null && len > maxContentLength) throw HttpAbort(413);
  final b = BytesBuilder(copy: false);
  await for (final chunk in r.read()) {
    b.add(chunk);
    if (b.length > maxContentLength) throw HttpAbort(413);
  }
  return b.toBytes();
}

Future<void> _parseForm(Req req) async {
  final mt = req.mimetype;
  if (req.bodyBytes.isEmpty) return;
  if (mt == 'application/x-www-form-urlencoded') {
    final s = utf8.decode(req.bodyBytes, allowMalformed: true);
    final q = Uri.splitQueryString(s);
    req.form = Map.of(q);
  } else if (mt == 'multipart/form-data') {
    final ct = req.raw.headers['content-type'] ?? '';
    final bm = RegExp(r'boundary=("?)([^";]+)\1').firstMatch(ct);
    if (bm == null) return;
    final boundary = bm.group(2)!;
    final parts = MimeMultipartTransformer(boundary).bind(Stream.value(req.bodyBytes));
    await for (final part in parts) {
      final cd = part.headers['content-disposition'] ?? '';
      final name = RegExp(r'\bname="([^"]*)"').firstMatch(cd)?.group(1);
      final fnM = RegExp(r'\bfilename="([^"]*)"').firstMatch(cd);
      final b = BytesBuilder(copy: false);
      await for (final c in part) {
        b.add(c);
      }
      if (name == null) continue;
      if (fnM != null) {
        if (!req.files.containsKey(name)) {
          req.files[name] = UploadedFile(fnM.group(1)!, part.headers['content-type'], b.toBytes());
        }
      } else {
        req.form.putIfAbsent(name, () => utf8.decode(b.toBytes(), allowMalformed: true));
      }
    }
  }
}
