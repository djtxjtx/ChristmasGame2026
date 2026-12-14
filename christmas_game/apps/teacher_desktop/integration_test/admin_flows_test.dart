// 통합 테스트 (Linux 데스크톱, 실제 내장 서버 isolate + 실제 HTTP + 실제 SQLite) — 교환 승인·선물 수령·학생·코인 지급 화면.
//
//   cd christmas_game/apps/teacher_desktop
//   xvfb-run -a flutter test integration_test/admin_flows_test.dart -d linux
//
// 흐름: 앱 시작 → 관리자 설정 → 상품 1개(관리자 API) → 학생 2명 HTTP 가입
//   ① [학생] → [내역·지급] → [이 학생에게 코인·별 지급] → [코인·별 지급]에서 50코인 지급 (UI) → 서버 잔액 확인
//   ② 학생이 HTTP 로 교환 신청 → [교환 승인] 대기 중 전체 선택 → [선택 승인] 확인 창(건수·코인) → 승인 → 결과 상자 → 서버 상태 approved
//   ③ [선물 수령] 수령 번호 입력 → 학생 카드 → [✅ 수령 완료] → 서버 상태 delivered, 미수령 0
//   ④ [학생] 명단 등록: CSV 미리보기(오류 줄 표시) → 칸 고치기 → 다시 검사 → 등록 → 결과 → 학생 표에 새 학생
// DISPLAY 가 있고 ImageMagick `import` 가 있으면 screenshots/ 에 화면을 저장한다(orders_*, pickup, awards_give, students*.png).
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cg_teacher_desktop/src/api/api_client.dart';
import 'package:cg_teacher_desktop/src/app.dart';
import 'package:cg_teacher_desktop/src/panels/roster_panel.dart';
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

/// 학생 휴대폰 흉내: 쿠키를 기억하는 작은 HTTP 클라이언트
class _Phone {
  final int port;
  final Map<String, String> cookies = {};
  _Phone(this.port);

  Future<Map<String, Object?>> call(String method, String path, [Map<String, Object?>? body]) async {
    final c = HttpClient()..findProxy = ((_) => 'DIRECT');
    try {
      final req = await c.openUrl(method, Uri.parse('http://127.0.0.1:$port$path'));
      req.headers.set('X-CG', '1');
      if (cookies.isNotEmpty) req.headers.set(HttpHeaders.cookieHeader, cookies.entries.map((e) => '${e.key}=${e.value}').join('; '));
      if (body != null) {
        req.headers.contentType = ContentType.json;
        req.write(jsonEncode(body));
      }
      final res = await req.close();
      for (final k in res.cookies) {
        cookies[k.name] = k.value;
      }
      final text = await utf8.decodeStream(res);
      try {
        return (jsonDecode(text) as Map).cast<String, Object?>();
      } catch (_) {
        return {'ok': false, 'status': res.statusCode};
      }
    } finally {
      c.close(force: true);
    }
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

Future<void> _until(WidgetTester t, bool Function() cond, {Duration timeout = const Duration(seconds: 15), String what = ''}) async {
  final end = DateTime.now().add(timeout);
  while (DateTime.now().isBefore(end)) {
    await t.pump();
    if (cond()) return;
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
  fail('시간 안에 되지 않음: $what');
}

bool _has(Key k) => find.byKey(k).evaluate().isNotEmpty;
bool _hasText(String s) => find.text(s).evaluate().isNotEmpty;

Future<void> _type(WidgetTester t, Key key, String text) async {
  t.widget<TextField>(find.byKey(key)).controller!.text = text;
  await t.pump();
}

Future<void> _tap(WidgetTester t, Key key) async {
  await t.ensureVisible(find.byKey(key));
  await t.pump();
  await t.tap(find.byKey(key));
  await t.pump();
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('코인 지급 → 교환 일괄 승인 → 선물 수령 → 명단 등록 (실제 서버)', (t) async {
    final tmp = Directory.systemTemp.createTempSync('cg_teacher_flows_');
    final port = await _freePort();
    final app = await buildTeacherApp(AppOptions(dataDir: tmp.path, port: port));
    await t.pumpWidget(app);
    await _until(t, () => _hasText('● 서버 실행 중 — 관리자 화면에서 행사를 관리하세요.'), what: '서버 시작');

    // 관리자 최초 설정
    await t.tap(find.byKey(const Key('open-admin')));
    await _until(t, () => _has(const Key('admin-setup-form')), what: '최초 설정 화면');
    await _type(t, const Key('admin-pw'), 'teacher-pw-1');
    await _type(t, const Key('admin-pw2'), 'teacher-pw-1');
    await t.tap(find.byKey(const Key('admin-submit')));
    await _until(t, () => _has(const Key('admin-shell')), what: '관리자 셸');
    final container = ProviderScope.containerOf(t.element(find.byType(RootScreen)));
    final ApiClient api = container.read(apiClientProvider);

    // 준비: 상품 1개 (관리자 API), 학생 2명 가입 (휴대폰 HTTP)
    final prod = await api.post('/api/admin/products', {'name': '초코바', 'price': 30, 'stock': 5, 'per_student_limit': 3, 'active': true});
    expect(prod.ok, isTrue, reason: '${prod.data}');
    final kim = _Phone(port), lee = _Phone(port);
    expect((await kim.call('POST', '/api/signup', {'name': '김산타', 'grade': '초3', 'pin': '4821'}))['ok'], isTrue);
    expect((await lee.call('POST', '/api/signup', {'name': '이루돌', 'grade': '중1', 'pin': '5823'}))['ok'], isTrue);
    final sts = await api.get('/api/admin/students');
    final kimId = ((sts['students'] as List).cast<Map>().firstWhere((s) => s['name'] == '김산타')['id'] as num).toInt();

    // ① 학생 → 내역·지급 → 코인·별 지급 화면 (김산타가 골라져 있음) → 50코인
    await t.tap(find.byKey(const Key('nav-students')));
    await _until(t, () => _has(Key('st-ledger-$kimId')), what: '학생 표');
    await _tap(t, Key('st-ledger-$kimId'));
    await _until(t, () => _has(const Key('ledger-dialog')), what: '내역 창');
    await t.tap(find.byKey(const Key('ledger-give')));
    await _until(t, () => _has(const Key('awards-screen')) && _hasText('1명 선택'), what: '코인·별 지급 화면(학생 골라짐)');
    await _type(t, const Key('award-act-name'), '눈싸움 1등팀');
    await _type(t, const Key('award-coins'), '50');
    await _type(t, const Key('award-stars'), '1');
    await _until(t, () => _hasText('선택한 1명에게 지급 (코인 50, 별 1)'), what: '지급 버튼 문구');
    await _shot(t, 'awards_give');
    await _tap(t, const Key('award-give'));
    await _until(t, () => _has(const Key('confirm-ok')), what: '지급 확인 창');
    await t.tap(find.byKey(const Key('confirm-ok')));
    await _until(t, () => _hasText('1명에게 지급했습니다.') || find.textContaining('눈싸움 1등팀').evaluate().length >= 2, what: '지급 완료');
    final sts2 = await api.get('/api/admin/students');
    final kim2 = (sts2['students'] as List).cast<Map>().firstWhere((s) => s['id'] == kimId);
    expect(kim2['coins_balance'], 50);
    expect(kim2['stars'], 1);

    // ② 학생 교환 신청 → 교환 승인(선택 승인 확인 창) — 자동 승인 없음: 신청만으로는 pending
    final shop = await kim.call('GET', '/api/shop');
    final pid = ((shop['products'] as List).cast<Map>().first['id'] as num).toInt();
    final ord = await kim.call('POST', '/api/shop/order', {'product_id': pid, 'qty': 1});
    expect(ord['ok'], isTrue, reason: '$ord');
    await t.tap(find.byKey(const Key('nav-orders')));
    await _until(t, () => _has(const Key('orders-screen')) && find.byType(Checkbox).evaluate().isNotEmpty, what: '교환 승인 표');
    var list = await api.get('/api/admin/order_batch/list?status=pending');
    expect((list['orders'] as List), hasLength(1));
    final oid = (((list['orders'] as List).first as Map)['id'] as num).toInt();
    await _tap(t, const Key('ord-select-all'));
    expect(_hasText('선택 1건'), isTrue);
    await _shot(t, 'orders_approve');
    await _tap(t, const Key('ord-approve-sel'));
    await _until(t, () => _has(const Key('ord-preview')), what: '선택 승인 확인 창');
    final summary = t.widget<Text>(find.byKey(const Key('pv-summary'))).textSpan!.toPlainText();
    expect(summary, '승인할 신청 1건 · 차감될 코인 합계 30');
    await _shot(t, 'orders_preview');
    list = await api.get('/api/admin/order_batch/list?status=pending');
    expect((list['orders'] as List), hasLength(1), reason: '확인 전에는 승인되지 않는다');
    await t.tap(find.byKey(const Key('ord-confirm-approve')));
    await _until(t, () => _has(const Key('ord-result')), what: '승인 결과');
    expect(t.widget<Text>(find.byKey(const Key('ord-result-text'))).data, '승인 1건');
    list = await api.get('/api/admin/order_batch/list?status=approved');
    final approved = (list['orders'] as List).cast<Map>().single;
    expect(approved['id'], oid);
    final code = '${approved['pickup_code']}';
    expect(code, hasLength(5));

    // ③ 선물 수령: 번호 입력(Enter) → 카드 → 수령 완료
    await t.tap(find.byKey(const Key('nav-pickup')));
    await _until(t, () => _has(const Key('pk-input')) && _hasText('미수령 선물 1건'), what: '선물 수령 화면');
    t.widget<TextField>(find.byKey(const Key('pk-input'))).onSubmitted!(code); // 스캐너/키보드 Enter 와 같음
    await _until(t, () => _has(const Key('pk-card')), what: '학생 카드');
    expect(_hasText('김산타 (초3)'), isTrue);
    await _shot(t, 'pickup');
    await t.tap(find.byKey(const Key('pk-done')));
    await _until(t, () => _hasText('✅ 수령 완료: 김산타(초3) 초코바 × 1'), what: '수령 완료');
    list = await api.get('/api/admin/order_batch/list?status=delivered');
    expect((list['orders'] as List), hasLength(1));
    await _until(t, () => _hasText('미수령 선물 0건'), what: '미수령 0건');

    // ④ 명단 등록: CSV → 미리보기(오류 1) → 고치기 → 다시 검사 → 등록 → 결과
    debugRosterFilePicker = () async => UploadFile(
      filename: 'roster.csv',
      bytes: Uint8List.fromList(utf8.encode('﻿이름,학년,비밀번호(선택)\n최트리,초2,\n정,초4,1234\n김산타,초3,\n')),
      contentType: 'text/csv',
    );
    addTearDown(() => debugRosterFilePicker = null);
    await t.tap(find.byKey(const Key('nav-students')));
    await _until(t, () => _has(const Key('roster-open')), what: '명단 등록 버튼');
    await _tap(t, const Key('roster-open'));
    await _tap(t, const Key('roster-file'));
    await _until(t, () => _has(const Key('roster-preview')), what: '명단 미리보기');
    expect(_hasText('등록 가능 1명'), isTrue);
    expect(_hasText('건너뜀 1명'), isTrue);
    expect(_hasText('오류 1명'), isTrue);
    await _shot(t, 'students_roster_preview');
    await _type(t, const Key('rr-1-name'), '정하늘');
    await _tap(t, const Key('roster-revalidate'));
    await _until(t, () => _hasText('등록 (2명)'), what: '다시 검사 후 2명');
    await _tap(t, const Key('roster-register'));
    await _until(t, () => _has(const Key('confirm-ok')), what: '등록 확인 창');
    await t.tap(find.byKey(const Key('confirm-ok')));
    await _until(t, () => _has(const Key('roster-result')), timeout: const Duration(seconds: 30), what: '등록 결과');
    expect(t.widget<Text>(find.byKey(const Key('roster-result-msg'))).data, '등록 2명 / 건너뜀 1명 / 오류 0명');
    expect(_has(const Key('roster-result-xlsx')), isTrue, reason: '이 컴퓨터(localhost)에서는 결과 파일 저장 가능');
    await _until(t, () => _hasText('정하늘') && _hasText('최트리'), what: '학생 표에 새 학생');
    final sts3 = await api.get('/api/admin/students');
    expect((sts3['students'] as List), hasLength(4));
    await _shot(t, 'students');

    // PIN 확인 (이 컴퓨터 = localhost)
    await _tap(t, Key('st-pin-view-$kimId'));
    await _until(t, () => _hasText('4821'), what: 'PIN 확인');

    await container.read(serverControllerProvider.notifier).shutdown();
    await t.pump();
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });
}
