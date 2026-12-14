// 통합 테스트 (Linux 데스크톱, 실제 내장 서버 isolate + 실제 HTTP + 실제 SQLite).
//
//   cd christmas_game/apps/teacher_desktop
//   xvfb-run -a flutter test integration_test/app_test.dart -d linux
//
// 흐름: 빈 포트 + 임시 데이터 폴더로 앱 시작 → 서버 자동 시작 → 관리자 최초 비밀번호 설정(로그인) → 대시보드 →
// 학생이 HTTP 로 회원가입 → 대시보드 KPI(전체 가입 학생)에 반영 확인 → 서버 강제 종료 → 감시자 자동 재시작 확인.
// DISPLAY 가 있고 ImageMagick `import` 가 있으면 screenshots/ 에 화면을 저장한다.
import 'dart:convert';
import 'dart:io';

import 'package:cg_teacher_desktop/src/app.dart';
import 'package:cg_teacher_desktop/src/state/app_options.dart';
import 'package:cg_teacher_desktop/src/state/providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

Future<int> _freePort() async {
  final s = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  final port = s.port;
  await s.close();
  return port;
}

Future<(int, Map<String, Object?>)> _http(String method, int port, String path, [Map<String, Object?>? body]) async {
  final c = HttpClient()..findProxy = ((_) => 'DIRECT');
  try {
    final req = await c.openUrl(method, Uri.parse('http://127.0.0.1:$port$path'));
    if (body != null) {
      req.headers.contentType = ContentType.json;
      req.write(jsonEncode(body));
    }
    final res = await req.close();
    final text = await utf8.decodeStream(res);
    Map<String, Object?> data = {};
    try {
      data = (jsonDecode(text) as Map).cast<String, Object?>();
    } catch (_) {}
    return (res.statusCode, data);
  } finally {
    c.close(force: true);
  }
}

String _screenshotDir() {
  final env = Platform.environment['CG_SCREENSHOT_DIR'];
  if (env != null && env.isNotEmpty) return env;
  var d = Directory.current.path;
  for (var i = 0; i < 6; i++) {
    if (File(p.join(d, 'pubspec.yaml')).existsSync() && File(p.join(d, 'pubspec.yaml')).readAsStringSync().contains('cg_teacher_desktop')) {
      return p.join(d, 'screenshots');
    }
    final cand = p.join(d, 'christmas_game', 'apps', 'teacher_desktop');
    if (Directory(cand).existsSync()) return p.join(cand, 'screenshots');
    d = p.dirname(d);
  }
  return p.join(Directory.systemTemp.path, 'cg_teacher_screenshots');
}

Future<void> _shot(WidgetTester t, String name) async {
  await t.pump();
  await Future<void>.delayed(const Duration(milliseconds: 400));
  await t.pump();
  final display = Platform.environment['DISPLAY'];
  if (display == null || display.isEmpty) return;
  final dir = Directory(_screenshotDir())..createSync(recursive: true);
  try {
    final r = await Process.run('import', ['-window', 'root', p.join(dir.path, '$name.png')]);
    if (r.exitCode != 0) debugPrint('screenshot $name failed: ${r.stderr}');
  } catch (e) {
    debugPrint('screenshot $name skipped: $e');
  }
}

/// 실제 시간으로 기다리며 조건이 될 때까지 프레임을 그린다.
Future<void> _until(WidgetTester t, bool Function() cond, {Duration timeout = const Duration(seconds: 15), String what = ''}) async {
  final end = DateTime.now().add(timeout);
  while (DateTime.now().isBefore(end)) {
    await t.pump();
    if (cond()) return;
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
  final errs = find.byKey(const Key('admin-login-error')).evaluate().map((e) => (e.widget as Text).data).toList();
  fail('시간 안에 되지 않음: $what (로그인 오류 표시: $errs)');
}

/// 입력칸에 글자 넣기. 실제 데스크톱(live) 바인딩에서는 같은 칸에 두 번째 enterText 가 앱에 전달되지 않을 때가 있어
/// (플랫폼 텍스트 입력 연결이 바뀜) 칸의 controller 에 직접 넣는다.
Future<void> _type(WidgetTester t, Key key, String text) async {
  t.widget<TextField>(find.byKey(key)).controller!.text = text;
  await t.pump();
}

String _kpiValue(WidgetTester t, String key) {
  final texts = find.descendant(of: find.byKey(Key(key)), matching: find.byType(Text)).evaluate().map((e) => (e.widget as Text).data).toList();
  return texts.isEmpty ? '' : '${texts.first}';
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('내장 서버 + 관리자 설정·로그인 + 대시보드 학생 가입 반영 + 자동 재시작', (t) async {
    final tmp = Directory.systemTemp.createTempSync('cg_teacher_it_');
    final port = await _freePort();
    final app = await buildTeacherApp(AppOptions(dataDir: tmp.path, port: port));
    await t.pumpWidget(app);

    // 1) 서버 자동 시작
    await _until(t, () => find.text('● 서버 실행 중 — 관리자 화면에서 행사를 관리하세요.').evaluate().isNotEmpty, what: '서버 시작');
    var (st, _) = await _http('GET', port, '/net-test');
    expect(st, 200);
    expect(File(p.join(tmp.path, 'christmas.db')).existsSync(), isTrue, reason: '임시 데이터 폴더에 DB');
    await _until(t, () => find.byKey(const Key('live-line')).evaluate().isNotEmpty, what: '상태 줄');
    await _shot(t, '01_server_status');

    // 2) 관리자: 최초 비밀번호 설정 → 로그인 상태
    await t.tap(find.byKey(const Key('open-admin')));
    await _until(t, () => find.byKey(const Key('admin-setup-form')).evaluate().isNotEmpty, what: '최초 설정 화면');
    await _shot(t, '02_admin_setup');
    await _type(t, (const Key('admin-pw')), 'teacher-pw-1');
    await _type(t, (const Key('admin-pw2')), 'teacher-pw-1');
    await t.tap(find.byKey(const Key('admin-submit')));
    await _until(t, () => find.byKey(const Key('admin-shell')).evaluate().isNotEmpty, what: '관리자 셸');
    // 앱 밖(다른 기기 흉내 아님, 쿠키 없음)에서는 관리자 API 가 막혀 있다
    final (st2, d2) = await _http('GET', port, '/api/admin/dashboard');
    expect(st2, 401);
    expect(d2['admin_login'], isTrue);

    // 로그아웃 → 다시 로그인 (실제 /api/admin/login)
    await t.tap(find.byKey(const Key('admin-logout')));
    await _until(t, () => find.byKey(const Key('admin-login-form')).evaluate().isNotEmpty, what: '로그인 화면');
    await _type(t, (const Key('admin-pw')), 'wrong-pw');
    await t.tap(find.byKey(const Key('admin-submit')));
    await _until(t, () => find.text('비밀번호가 맞지 않습니다.').evaluate().isNotEmpty, what: '틀린 비밀번호 오류');
    await _type(t, (const Key('admin-pw')), 'teacher-pw-1');
    await t.tap(find.byKey(const Key('admin-submit')));
    await _until(t, () => find.byKey(const Key('admin-shell')).evaluate().isNotEmpty, what: '다시 로그인');

    // 3) 대시보드
    await t.tap(find.byKey(const Key('nav-dash')));
    await _until(t, () => find.byKey(const Key('kpi-total-students')).evaluate().isNotEmpty, what: '대시보드 KPI');
    expect(_kpiValue(t, 'kpi-total-students'), '0');

    // 4) 학생이 HTTP 로 가입 → 대시보드(5초 새로 고침)에 반영
    final (st3, d3) = await _http('POST', port, '/api/signup', {'name': '김산타', 'grade': '초3', 'pin': '4821'});
    expect(st3, 200, reason: '$d3');
    expect(d3['ok'], isTrue);
    await _until(t, () => _kpiValue(t, 'kpi-total-students') == '1', timeout: const Duration(seconds: 12), what: '가입 학생 수 1');
    expect(_kpiValue(t, 'kpi-online'), '1'); // 가입 직후 last_seen = 지금
    await _shot(t, '03_dashboard');

    // 다른 구현 화면들 열어 보기
    await t.tap(find.byKey(const Key('nav-event')));
    await _until(t, () => find.byKey(const Key('event-panel')).evaluate().isNotEmpty, what: '행사 종료 화면');
    await _shot(t, '04_event_results');
    await t.tap(find.byKey(const Key('nav-network')));
    await _until(t, () => find.byKey(const Key('net-base-url')).evaluate().isNotEmpty, what: '네트워크 설정');
    await _shot(t, '05_network_settings');
    await t.tap(find.byKey(const Key('nav-students')));
    await _until(t, () => find.byKey(const Key('placeholder-screen')).evaluate().isNotEmpty, what: 'placeholder');
    await _shot(t, '06_placeholder_students');

    // 5) 자동 재시작: HTTP 서버를 강제로 닫으면 감시자가 3초 안에 같은 포트로 다시 띄운다
    final container = ProviderScope.containerOf(t.element(find.byType(RootScreen)));
    await container.read(engineProvider).simulateCrash();
    await _until(t, () => container.read(serverControllerProvider).restartMsg.contains('자동으로 다시 시작'), timeout: const Duration(seconds: 8), what: '자동 재시작 알림');
    final (st4, _) = await _http('GET', port, '/net-test');
    expect(st4, 200, reason: '재시작 후 같은 포트로 응답');
    // 세션 쿠키는 서버 재시작 뒤에도 유효(서명 키는 DB) → 대시보드 계속 동작
    final dash = await container.read(apiClientProvider).get('/api/admin/dashboard');
    expect(dash.ok, isTrue);
    expect(dash['total_students'], 1);
    final status = await container.read(engineProvider).status();
    expect(status.restarts, 1);
    await t.tap(find.byKey(const Key('tab-server')));
    await _until(t, () => find.byKey(const Key('info-line')).evaluate().isNotEmpty, what: '상태 창 재시작 알림');
    await _shot(t, '07_server_status_after_restart');
    // logs/server.log 에 기록
    final log = File(p.join(tmp.path, 'logs', 'server.log')).readAsStringSync();
    expect(log, contains('자동으로 다시 시작'));

    // 정리: 서버 중지 + 엔진 종료
    await container.read(serverControllerProvider.notifier).shutdown();
    await t.pump();
    final ok = await _http('GET', port, '/net-test').then((r) => r.$1).catchError((_) => -1);
    expect(ok, -1, reason: '종료 후에는 접속되지 않아야 한다');
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });
}
