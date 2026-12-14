// 경로 이동 도우미. 앱 화면은 해시 주소(/#/map …), 서버가 처리하는 주소(/t/코드, /l/토큰, /teacher, /admin …)는
// 전체 페이지 이동으로 연다. 자세한 대응표: apps/student_web/ROUTES.md
import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';

import 'env.dart';

/// 앱(해시 라우트)이 그리는 경로의 첫 마디
const _appRoots = {
  '', 'join', 'login', 'map', 'play', 'shop', 'ranking', 'me', 'msg', 'treasure', 'net-test', 'setup', 'board', 'awards', 'about',
};

/// '/setup/<토큰>' 처럼 서버가 쿠키를 심는 주소는 서버로
bool isServerPath(String path) {
  final p = Uri.parse(path).path;
  final seg = p.split('/').where((s) => s.isNotEmpty).toList();
  if (seg.isEmpty) return false;
  if (!_appRoots.contains(seg.first)) return true;
  if (seg.first == 'setup' && seg.length > 1) return true;
  return false;
}

/// legacy 'next' 검사: 외부 주소로 이동 방지
String? safeNext(String? next) {
  if (next == null || next.isEmpty) return null;
  if (!RegExp(r'^/[A-Za-z0-9_\-/?=&.]*$').hasMatch(next)) return null;
  if (next.startsWith('//')) return null;
  return next;
}

void goPath(BuildContext context, String path, {bool replace = false}) {
  if (isServerPath(path)) {
    if (replace) {
      Env.replace(path);
    } else {
      Env.assign(path);
    }
    return;
  }
  GoRouter.of(context).go(path);
}

String loginPath(String next) => '/login?next=${Uri.encodeQueryComponent(next)}';

/// 안내 화면(legacy message.html) 주소
String msgPath(String title, String body, {String link = '/map', String linkText = '미션 지도로 가기'}) =>
    Uri(path: '/msg', queryParameters: {'title': title, 'body': body, 'link': link, 'link_text': linkText}).toString();
