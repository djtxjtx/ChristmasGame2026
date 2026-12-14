// 서버 REST API 호출 (legacy XC.api 와 같은 동작).
// - 같은 출처(same-origin) 쿠키 세션. 외부 주소로는 절대 요청하지 않는다(경로는 항상 '/' 로 시작).
// - 응답 JSON 에 _status(HTTP 상태)를 넣고, 실패 응답에 ok 가 없으면 ok=false 를 넣는다.
// - 서버가 덧붙인 "xnotice"(공지·도움 요청 상태)를 읽어 알림 띠에 넘긴다(새 주기 조회를 만들지 않음).
import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';

import 'package:web/web.dart' as web;

typedef Json = Map<String, dynamic>;

class ApiError implements Exception {
  ApiError(this.message);
  final String message;
  @override
  String toString() => 'ApiError($message)';
}

/// 네트워크 오류 시 던진다(서버가 응답하지 않음). 응답이 온 경우(4xx/5xx 포함)는 Json 으로 돌려준다.
class Api {
  Api._();

  static final List<void Function(Json xnotice, String path)> _noticeListeners = [];
  static void onXNotice(void Function(Json x, String path) f) => _noticeListeners.add(f);

  /// 테스트에서 바꿔 끼울 수 있는 전송 함수 (method, url, bodyJson) → (status, text)
  static Future<(int, String)> Function(String method, String url, String? body, bool keepalive, Map<String, String> headers) transport = _fetch;

  static Future<(int, String)> _fetch(String method, String url, String? body, bool keepalive, Map<String, String> extra) async {
    if (!url.startsWith('/')) throw ApiError('외부 주소 요청 금지: $url');
    final headers = web.Headers();
    if (body != null) headers.append('Content-Type', 'application/json');
    extra.forEach((k, v) => headers.append(k, v));
    final init = web.RequestInit(
      method: method,
      credentials: 'same-origin',
      headers: headers,
      keepalive: keepalive,
    );
    if (body != null) init.body = body.toJS;
    final web.Response r = await web.window.fetch(url.toJS, init).toDart;
    final String text = (await r.text().toDart).toDart;
    return (r.status, text);
  }

  static Future<Json> get(String url) => call('GET', url);
  static Future<Json> post(String url, [Object? body, bool keepalive = false]) =>
      call('POST', url, body: body ?? const {}, keepalive: keepalive);

  static Future<Json> call(String method, String url, {Object? body, bool keepalive = false, Map<String, String> headers = const {}}) async {
    final (status, text) = await transport(method, url, body == null ? null : jsonEncode(body), keepalive, headers);
    Json data;
    try {
      final d = jsonDecode(text);
      data = d is Map<String, dynamic> ? d : <String, dynamic>{};
    } catch (_) {
      data = <String, dynamic>{};
    }
    data['_status'] = status;
    if ((status < 200 || status >= 300) && !data.containsKey('ok')) data['ok'] = false;
    final x = data['xnotice'];
    if (x is Map<String, dynamic>) {
      for (final f in _noticeListeners) {
        try {
          f(x, url);
        } catch (_) {}
      }
    }
    return data;
  }
}

/// 자주 쓰는 JSON 꺼내기 도우미
extension JsonX on Json {
  String s(String k, [String d = '']) {
    final v = this[k];
    if (v == null) return d;
    return v is String ? v : v.toString();
  }

  int i(String k, [int d = 0]) {
    final v = this[k];
    if (v is int) return v;
    if (v is num) return v.toInt();
    if (v is String) return int.tryParse(v) ?? d;
    return d;
  }

  bool b(String k) {
    final v = this[k];
    return v == true || v == 1;
  }

  Json m(String k) {
    final v = this[k];
    return v is Map<String, dynamic> ? v : <String, dynamic>{};
  }

  Json? mo(String k) {
    final v = this[k];
    return v is Map<String, dynamic> ? v : null;
  }

  List<Json> l(String k) {
    final v = this[k];
    if (v is! List) return const [];
    return v.whereType<Map<String, dynamic>>().toList();
  }

  bool get ok => this['ok'] == true;
  bool get loginRequired => this['login_required'] == true;
  int get status => i('_status');
}
