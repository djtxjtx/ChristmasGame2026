/// 공통 도우미 (Python server.py 의 page, message_page, current_student, is_admin, student_required, admin_required …).
/// 모든 기능 모듈이 이 파일을 쓴다. 로그인·권한 규칙은 여기 한 곳에만 둔다.
library;

import 'dart:async';
import 'dart:io';

import 'package:cg_core/cg_core.dart';
import 'package:path/path.dart' as p;
import 'package:shelf/shelf.dart' as shelf;

import 'clock.dart';
import 'config.dart';
import 'db.dart' as db;
import 'security.dart' as security;
import 'student_web.dart' as student_web;
import 'web.dart';

final RegExp tagCodeRe = RegExp(r'^[A-Za-z0-9_\-]{1,24}$');
final RegExp gameIdRe = RegExp(r'^[a-z0-9_\-]{2,40}$');

String pagesDir() => p.join(Config.instance.staticDir, 'student');
String adminDir() => p.join(Config.instance.staticDir, 'admin');

/// page(name, folder, **vars) — HTML 파일의 {{키}} 를 HTML 이스케이프한 값으로 바꾼다.
shelf.Response page(String name, {String? folder, Map<String, Object?> vars = const {}, int status = 200}) {
  var text = File(p.join(folder ?? pagesDir(), name)).readAsStringSync();
  vars.forEach((k, v) => text = text.replaceAll('{{$k}}', htmlEscape(pyStr(v))));
  return htmlResponse(text, status: status, headers: {'cache-control': 'no-store'});
}

/// 학생 웹(Flutter)이 켜져 있으면 안내 HTML 대신 302 `/#/msg?…` (apps/student_web/ROUTES.md).
shelf.Response messagePage(String title, String body,
    {String link = '/map', String linkText = '미션 지도로 가기', int status = 200}) {
  if (student_web.enabled) return student_web.messageRedirect(title, body, link: link, linkText: linkText);
  return page('message.html', vars: {'title': title, 'body': body, 'link': link, 'link_text': linkText}, status: status);
}

/// current_student() — 세션의 학생 행. 무효면 세션에서 sid 를 지운다. 30초마다 last_seen 갱신.
db.Row? currentStudent(Req req) {
  final sid = req.session['sid'];
  if (!truthy(sid)) return null;
  final st = db.q1('SELECT * FROM students WHERE id=?', [sid]);
  if (st == null || st.t('disabled') || st['session_ver'] != req.session['sv']) {
    req.session.pop('sid');
    return null;
  }
  final last = st.d('last_seen');
  if (last == null || last == 0 || now() - last > 30) {
    db.tx((c) => c.exec('UPDATE students SET last_seen=? WHERE id=?', [now(), st['id']]));
  }
  return st;
}

bool isAdmin(Req req) {
  if (!truthy(req.session['admin'])) return false;
  final ver = db.getSetting('admin_pw_ver', 0);
  final apv = req.session['apv'];
  return apv == ver || (apv is num && ver is num && apv == ver);
}

/// 직접 접속한 주소만 사용(프록시 헤더는 믿지 않는다).
bool remoteIsLocal(Req req) => security.isLocal(req.remoteAddr);

typedef StudentHandler = FutureOr<shelf.Response> Function(Req req, db.Row st);

Handler studentRequired(StudentHandler fn) => (req) {
      final st = currentStudent(req);
      if (st == null) return err('로그인이 필요해요.', 401, {'login_required': true});
      return fn(req, st);
    };

Handler adminRequired(Handler fn) => (req) {
      if (!isAdmin(req)) return err('관리자 로그인이 필요합니다.', 401, {'admin_login': true});
      if (const ['POST', 'PUT', 'DELETE'].contains(req.method) && req.header('X-CG') != '1') {
        return err('잘못된 요청입니다.', 403);
      }
      return fn(req);
    };

String modeLabel(String m) =>
    const {'free': '자유 게임 모드', 'tour': 'NFC 미션 투어 모드', 'ordered': '지정 순서 미션 모드'}[m] ?? m;

/// v3.6: 남은 시간은 어디에도 표시하지 않는다(항상 null).
Object? eventRemaining() => null;

String? gameIconUrl(db.Row g) {
  final f = g['icon_file'];
  return truthy(f) ? '/media/games/$f' : null;
}

/// Python `int(x)` 를 시도하고 실패하면 null (TypeError/ValueError).
int? tryInt(Object? v) {
  try {
    return pyInt(v);
  } on PyValueError {
    return null;
  } on PyTypeError {
    return null;
  }
}

/// Python 문자열 자르기 `s[:n]` (코드 포인트 기준).
String cut(String s, int n) => pyLeft(s, n);
