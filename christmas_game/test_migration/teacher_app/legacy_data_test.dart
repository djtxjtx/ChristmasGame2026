// 교사용 데스크톱 앱 + Python 판이 만든 데이터 폴더 (test_migration 5단계).
//
// teacher_app_test.sh 가 이 파일을 작업 공간 사본의 apps/teacher_desktop/integration_test/ 에 넣고 돌린다
// (공용 build/linux 와 겹치지 않게). 직접 돌리려면:
//   CG_MIGRATION_DATA=<데이터 폴더 사본> CG_MIGRATION_EXPECT=<teacher_expect.json> \
//     xvfb-run -a flutter test integration_test/legacy_data_test.dart -d linux
//
// 확인: 앱 내장 서버가 그 폴더로 시작(시작 백업) → 예전 관리자 비밀번호로 로그인(최초 설정 화면이 아님) → 대시보드 KPI = Python 값
// → [학생] 표에 모든 학생 → PIN [확인] = 원래 PIN(Fernet pin.key) → [협찬·홍보 관리] 협찬사 목록 + 로고 그림이 실제로 그려짐.
import 'dart:convert';
import 'dart:io';

import 'package:cg_teacher_desktop/src/api/api_client.dart';
import 'package:cg_teacher_desktop/src/app.dart';
import 'package:cg_teacher_desktop/src/state/app_options.dart';
import 'package:cg_teacher_desktop/src/state/providers.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

Future<int> _freePort() async {
  final s = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  final port = s.port;
  await s.close();
  return port;
}

Future<void> _shot(WidgetTester t, String name) async {
  await t.pump();
  await Future<void>.delayed(const Duration(milliseconds: 400));
  await t.pump();
  final display = Platform.environment['DISPLAY'];
  final dir = Platform.environment['CG_SCREENSHOT_DIR'];
  if (display == null || display.isEmpty || dir == null || dir.isEmpty) return;
  Directory(dir).createSync(recursive: true);
  try {
    await Process.run('import', ['-window', 'root', p.join(dir, '$name.png')]);
  } catch (_) {}
}

Future<void> _until(WidgetTester t, bool Function() cond, {Duration timeout = const Duration(seconds: 20), String what = ''}) async {
  final end = DateTime.now().add(timeout);
  while (DateTime.now().isBefore(end)) {
    await t.pump();
    if (cond()) return;
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
  fail('시간 안에 되지 않음: $what');
}

bool _has(Finder f) => f.evaluate().isNotEmpty;

Future<void> _type(WidgetTester t, Key key, String text) async {
  t.widget<TextField>(find.byKey(key)).controller!.text = text;
  await t.pump();
}

/// 관리자 화면 본문(가장 높은 세로 Scrollable)을 내려 [f] 가 만들어지게 한다.
Future<void> _reveal(WidgetTester t, Finder f) async {
  if (_has(f)) return;
  final nav = find.descendant(of: find.byKey(const Key('admin-nav')), matching: find.byType(Scrollable)).evaluate().toSet();
  final cands = find.descendant(of: find.byKey(const Key('admin-shell')), matching: find.byType(Scrollable)).evaluate().where((e) {
    final w = e.widget as Scrollable;
    return !nav.contains(e) && w.axisDirection == AxisDirection.down && w.physics is! NeverScrollableScrollPhysics;
  }).toList();
  if (cands.isEmpty) return;
  cands.sort((a, b) => (b.size?.height ?? 0).compareTo(a.size?.height ?? 0));
  final body = cands.first;
  for (final delta in [250.0, -250.0]) {
    try {
      await t.scrollUntilVisible(f, delta, scrollable: find.byElementPredicate((x) => x == body), maxScrolls: 120);
      return;
    } catch (_) {}
  }
}

Future<void> _tap(WidgetTester t, Finder f) async {
  await _reveal(t, f);
  await t.ensureVisible(f);
  await t.pump();
  await t.tap(f);
  await t.pump();
}

String _kpi(WidgetTester t, String key) {
  final texts = find.descendant(of: find.byKey(Key(key)), matching: find.byType(Text)).evaluate().map((e) => (e.widget as Text).data).toList();
  return texts.isEmpty ? '' : '${texts.first}';
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Python 판 데이터 폴더를 교사용 앱이 그대로 연다', (t) async {
    final data = Platform.environment['CG_MIGRATION_DATA'] ?? '';
    final expectPath = Platform.environment['CG_MIGRATION_EXPECT'] ?? '';
    expect(Directory(data).existsSync(), isTrue, reason: 'CG_MIGRATION_DATA 폴더');
    final exp = jsonDecode(File(expectPath).readAsStringSync()) as Map<String, dynamic>;
    final pins = (exp['pins'] as Map).cast<String, String>();
    final dash = (exp['dashboard'] as Map).cast<String, dynamic>();
    final sponsors = (exp['sponsors'] as List).cast<String>();
    final backupsBefore = Directory(p.join(data, 'backups')).listSync().map((e) => p.basename(e.path)).toSet();

    final port = await _freePort();
    await t.pumpWidget(await buildTeacherApp(AppOptions(dataDir: data, port: port)));
    await _until(t, () => _has(find.text('● 서버 실행 중 — 관리자 화면에서 행사를 관리하세요.')), what: '서버 시작');
    final newBackups = Directory(p.join(data, 'backups')).listSync().map((e) => p.basename(e.path)).toSet().difference(backupsBefore);
    expect(newBackups.where((n) => n.endsWith('_startup.db')), hasLength(1), reason: '앱 내장 서버의 시작 백업');
    await _shot(t, 'legacy_01_server');

    // 관리자: 이미 비밀번호가 있으므로 최초 설정이 아니라 로그인 화면
    await t.tap(find.byKey(const Key('open-admin')));
    await _until(t, () => _has(find.byKey(const Key('admin-login-form'))), what: '로그인 화면(최초 설정 아님)');
    expect(_has(find.byKey(const Key('admin-setup-form'))), isFalse);
    await _type(t, const Key('admin-pw'), 'wrong-password');
    await t.tap(find.byKey(const Key('admin-submit')));
    await _until(t, () => _has(find.text('비밀번호가 맞지 않습니다.')), what: '틀린 비밀번호');
    await _type(t, const Key('admin-pw'), exp['admin_password'] as String);
    await t.tap(find.byKey(const Key('admin-submit')));
    await _until(t, () => _has(find.byKey(const Key('admin-shell'))), what: '예전 비밀번호로 로그인');
    final container = ProviderScope.containerOf(t.element(find.byType(RootScreen)));
    final ApiClient api = container.read(apiClientProvider);

    // 대시보드 KPI = Python 이 같은 데이터로 낸 값
    await _until(t, () => _has(find.byKey(const Key('kpi-total-students'))), what: '대시보드');
    expect(_kpi(t, 'kpi-total-students'), '${dash['total_students']}');
    expect(_kpi(t, 'kpi-total-students'), '${exp['students']}');
    if (dash['unpicked_orders'] != null) expect(_kpi(t, 'kpi-unpicked'), '${dash['unpicked_orders']}');
    for (final k in ['mission_total', 'pending_orders', 'all_complete_students']) {
      expect(_has(find.text('${dash[k]}')), isTrue, reason: 'KPI $k = ${dash[k]}');
    }
    expect(_has(find.text('${dash['completion_rate']}%')), isTrue, reason: '완료율');
    expect(_has(find.text('${dash['mode_label']}')), isTrue, reason: '운영 모드');
    final d = await api.get('/api/admin/dashboard');
    for (final k in ['total_students', 'mission_total', 'completion_rate', 'all_complete_students', 'pending_orders', 'unpicked_orders', 'mode_label']) {
      expect(d[k], dash[k], reason: 'dashboard.$k');
    }
    await _shot(t, 'legacy_02_dashboard');

    // 학생: 모든 학생이 표에 + PIN 확인
    await _tap(t, find.byKey(const Key('nav-students')));
    await _until(t, () => _has(find.byKey(const Key('students-screen'))), what: '학생 화면');
    final sts = ((await api.get('/api/admin/students'))['students'] as List).cast<Map>();
    expect(sts, hasLength(exp['students'] as int));
    expect({for (final s in sts) '${s['name']}'}, pins.keys.toSet());
    final table = find.byKey(const Key('st-table'));
    await _reveal(t, table);
    await _until(t, () => _has(table), what: '학생 표');
    expect(_has(find.text('총 ${exp['students']}명 · "완료"는 현재 활성 미션 기준')), isTrue);
    for (final s in sts) {
      // TableRow 의 key 는 위젯 key 가 아니어서 이름 글자로 찾는다(표는 한 번에 모두 그려짐).
      expect(_has(find.descendant(of: table, matching: find.text('${s['name']}'))), isTrue, reason: '학생 표에 ${s['name']}');
    }
    await _shot(t, 'legacy_03_students');
    // 화면에서 PIN 확인 (명단 등록 자동 PIN · 예전 학생 · 회원가입 학생)
    final byName = {for (final s in sts) '${s['name']}': s['id']};
    for (final name in ['남궁민', '문성인', '오준서']) {
      final sid = byName[name];
      await _tap(t, find.byKey(Key('st-pin-view-$sid')));
      await _until(t, () => _has(find.descendant(of: find.byKey(Key('st-pin-$sid')), matching: find.text(pins[name]!))) ||
          (find.byKey(Key('st-pin-$sid')).evaluate().isNotEmpty &&
              (find.byKey(Key('st-pin-$sid')).evaluate().first.widget is SelectableText) &&
              (find.byKey(Key('st-pin-$sid')).evaluate().first.widget as SelectableText).data == pins[name]),
          what: '$name PIN 표시');
    }
    // 나머지는 같은 API(앱이 쓰는 localhost 클라이언트)로 전부 확인
    for (final s in sts) {
      final r = await api.get('/api/admin/students/${s['id']}/pin');
      expect(r['pin'], pins['${s['name']}'], reason: '${s['name']} PIN');
    }
    await _shot(t, 'legacy_04_pins');

    // 협찬·홍보: 협찬사 + 로고 그림
    await _tap(t, find.byKey(const Key('nav-promo')));
    await _until(t, () => _has(find.byKey(const Key('promo-screen'))), what: '협찬 화면');
    final promo = await api.get('/api/admin/promo');
    final list = (promo['sponsors'] as List).cast<Map>();
    expect([for (final s in list) '${s['name']}'], sponsors);
    var logos = 0;
    for (final s in list.where((s) => s['archived'] != true)) {
      final row = find.byKey(ValueKey('sponsor-${s['id']}'));
      await _reveal(t, row);
      expect(_has(row), isTrue, reason: '협찬사 ${s['name']}');
      expect(_has(find.descendant(of: row, matching: find.text('${s['name']}'))), isTrue);
      if (s['logo_s'] != null) {
        await _until(t, () => find.descendant(of: row, matching: find.byType(Image)).evaluate().length >= 2,
            what: '${s['name']} 로고(밝은·어두운 배경)');
        logos++;
      }
    }
    expect(logos, greaterThanOrEqualTo(4), reason: 'PNG(투명)·JPG·WebP 로고');
    await _reveal(t, find.byKey(const Key('promo-archived')));
    expect(_has(find.byKey(const Key('promo-archived'))), isTrue, reason: '보관 협찬사');
    await _shot(t, 'legacy_05_promo');

    await container.read(serverControllerProvider.notifier).shutdown();
    await t.pump();
  });
}
