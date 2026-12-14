/// 내장 서버의 관리자 REST API 를 부르는 공용 클라이언트 (legacy admin.js 의 `api()` / `apiConfirm()` / `upload()`).
///
/// - 앱은 자기 서버에 `http://127.0.0.1:<포트>` 로 접속한다 → 서버 입장에서 localhost 접속이므로
///   "최초 비밀번호 설정·학생 PIN 보기·로그인 카드 인쇄는 서버 컴퓨터에서만" 규칙이 브라우저 관리자 화면과 똑같이 적용된다.
/// - 세션 쿠키(`xmas_session`)는 메모리 쿠키 저장소에 보관한다(앱을 끄면 다시 로그인).
/// - 변경 요청(POST/PUT/DELETE)에는 항상 `X-CG: 1` 헤더 (서버의 CSRF 방지 규칙).
/// - 응답에 `admin_login: true` 가 오면 [onAdminLoginRequired] 를 불러 로그인 화면으로 돌아간다(legacy: location.reload()).
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

/// HTTP 응답 원본.
class RawResponse {
  final int status;
  final Uint8List body;
  final Map<String, String> headers; // 소문자 이름
  const RawResponse(this.status, this.body, [this.headers = const {}]);
}

/// JSON API 결과. 서버 응답 형식: `{ok: true, ...}` 또는 `{ok: false, error: "..."}`.
class ApiResult {
  final int status;
  final Map<String, Object?> data;
  const ApiResult(this.status, this.data);

  bool get ok => data['ok'] == true;
  String? get error => data['error'] as String?;
  String? get message => data['message'] as String?;
  bool get needConfirm => data['need_confirm'] == true;
  bool get adminLogin => data['admin_login'] == true;
  bool get cancelled => data['cancelled'] == true;
  Object? operator [](String key) => data[key];

  /// 사용자에게 보일 실패 문구
  String get errorText => error ?? '실패했습니다.';

  static const cancelledResult = ApiResult(0, {'ok': false, 'cancelled': true});
}

/// 파일 받기 결과 (엑셀·zip·CSV·인쇄 HTML).
class Download {
  final int status;
  final Uint8List bytes;
  final String? filename;
  final String contentType;
  const Download(this.status, this.bytes, this.filename, this.contentType);
  bool get ok => status == 200;
}

/// 업로드할 파일 하나.
class UploadFile {
  final String field;
  final String filename;
  final Uint8List bytes;
  final String contentType;
  const UploadFile({this.field = 'file', required this.filename, required this.bytes, required this.contentType});
}

class ApiClient {
  String baseUrl;
  final Map<String, String> _cookies = {};
  final HttpClient _http = HttpClient()
    ..findProxy =
        ((_) => 'DIRECT') // 자기 컴퓨터 서버: 프록시를 거치지 않는다
    ..connectionTimeout = const Duration(seconds: 5);

  /// 관리자 세션이 끊겼을 때(401 admin_login) 부른다.
  void Function()? onAdminLoginRequired;

  ApiClient({this.baseUrl = 'http://127.0.0.1:8080'});

  bool get hasSession => _cookies.containsKey('xmas_session');
  void clearCookies() => _cookies.clear();

  Uri uri(String path) => Uri.parse(baseUrl + path);

  /// 낮은 단계 HTTP. 테스트에서는 이 메서드만 바꿔 끼우면 된다.
  Future<RawResponse> request(String method, String path, {Map<String, String>? headers, List<int>? body}) async {
    final req = await _http.openUrl(method, uri(path));
    req.followRedirects = false;
    if (_cookies.isNotEmpty) {
      req.headers.set(HttpHeaders.cookieHeader, _cookies.entries.map((e) => '${e.key}=${e.value}').join('; '));
    }
    headers?.forEach(req.headers.set);
    if (body != null) {
      req.contentLength = body.length;
      req.add(body);
    }
    final res = await req.close();
    for (final c in res.cookies) {
      if (c.value.isEmpty || c.maxAge == 0) {
        _cookies.remove(c.name);
      } else {
        _cookies[c.name] = c.value;
      }
    }
    final bytes = await res.fold<BytesBuilder>(BytesBuilder(copy: false), (b, d) => b..add(d)).then((b) => b.takeBytes());
    final hs = <String, String>{};
    res.headers.forEach((name, values) => hs[name.toLowerCase()] = values.join(', '));
    return RawResponse(res.statusCode, bytes, hs);
  }

  Future<ApiResult> _json(String method, String path, {Map<String, String>? headers, List<int>? body}) async {
    RawResponse r;
    try {
      r = await request(method, path, headers: {'X-CG': '1', ...?headers}, body: body);
    } on SocketException {
      return const ApiResult(0, {'ok': false, 'error': '서버에 연결할 수 없습니다. 서버가 켜져 있는지 확인하세요.'});
    } on HttpException catch (e) {
      return ApiResult(0, {'ok': false, 'error': '서버 연결 오류: ${e.message}'});
    } on TimeoutException {
      return const ApiResult(0, {'ok': false, 'error': '서버 응답이 없습니다.'});
    }
    Map<String, Object?> data;
    try {
      final d = jsonDecode(utf8.decode(r.body));
      data = d is Map ? d.cast<String, Object?>() : {'ok': false, 'error': '응답 오류 (${r.status})'};
    } catch (_) {
      data = {'ok': false, 'error': '응답 오류 (${r.status})'};
    }
    final res = ApiResult(r.status, data);
    if (res.adminLogin) onAdminLoginRequired?.call();
    return res;
  }

  Future<ApiResult> get(String path) => _json('GET', path);

  Future<ApiResult> post(String path, [Map<String, Object?>? body]) =>
      _json('POST', path, headers: {'Content-Type': 'application/json'}, body: utf8.encode(jsonEncode(body ?? const {})));

  /// 학생 기록에 영향이 있는 변경: 서버가 `need_confirm` 을 주면 [confirm] (확인 창) → `confirm: true` 로 다시 보낸다.
  Future<ApiResult> postConfirm(String path, Map<String, Object?> body, Future<bool> Function(String message) confirm) async {
    final r = await post(path, body);
    if (!r.needConfirm) return r;
    if (!await confirm(r.message ?? '')) return ApiResult.cancelledResult;
    return post(path, {...body, 'confirm': true});
  }

  /// multipart/form-data 업로드 (legacy upload(url, file, extra)).
  Future<ApiResult> upload(String path, {UploadFile? file, Map<String, String> fields = const {}}) {
    final boundary = '----cg${Random().nextInt(1 << 32).toRadixString(16)}${DateTime.now().microsecondsSinceEpoch}';
    final b = BytesBuilder();
    void line(String s) => b.add(utf8.encode('$s\r\n'));
    fields.forEach((k, v) {
      line('--$boundary');
      line('Content-Disposition: form-data; name="$k"');
      line('');
      line(v);
    });
    if (file != null) {
      line('--$boundary');
      line('Content-Disposition: form-data; name="${file.field}"; filename="${file.filename.replaceAll('"', '')}"');
      line('Content-Type: ${file.contentType}');
      line('');
      b.add(file.bytes);
      line('');
    }
    line('--$boundary--');
    return _json('POST', path, headers: {'Content-Type': 'multipart/form-data; boundary=$boundary'}, body: b.takeBytes());
  }

  /// 파일 받기 (관리자 세션 쿠키 포함). 파일 이름은 Content-Disposition 에서 읽는다.
  Future<Download> download(String path) async {
    try {
      final r = await request('GET', path, headers: {'X-CG': '1'});
      if (r.status == 401) onAdminLoginRequired?.call();
      return Download(r.status, r.body, filenameFromDisposition(r.headers['content-disposition']), r.headers['content-type'] ?? '');
    } on SocketException {
      return Download(0, Uint8List(0), null, '');
    }
  }

  void close() => _http.close(force: true);
}

/// `attachment; filename=a.xlsx; filename*=UTF-8''%ED%95%9C.xlsx` → 한글 이름 우선
String? filenameFromDisposition(String? cd) {
  if (cd == null) return null;
  final star = RegExp(r"filename\*=UTF-8''([^;]+)", caseSensitive: false).firstMatch(cd);
  if (star != null) {
    try {
      return Uri.decodeComponent(star.group(1)!.trim());
    } catch (_) {}
  }
  final plain = RegExp(r'filename="?([^";]+)"?', caseSensitive: false).firstMatch(cd);
  return plain?.group(1)?.trim();
}
