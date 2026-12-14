// 통합 테스트 (Linux 데스크톱, 실제 내장 서버 isolate + 실제 HTTP + 실제 SQLite):
// 협찬·홍보 관리 · 휴대폰 화면 미리보기 · 랭킹 학년대 · 도움말 번역 · 운영 설정(Wi-Fi).
//
//   cd christmas_game/apps/teacher_desktop
//   xvfb-run -a flutter test integration_test/settings_screens_test.dart -d linux
//
// 파일 창·브라우저는 filePickersProvider 를 바꿔 끼워 대신한다(그 밖은 모두 실제).
// 흐름: 서버 시작 → 관리자 최초 비밀번호 → [협찬·홍보 관리] 협찬사 추가 + 로고 업로드 + 노출 위치 → 설정 zip 내보내기 → 그 zip 가져오기
// → 휴대폰 화면 미리보기 주소(표)로 실제 페이지 받기(320·375·430 iframe), 표 없이는 /admin 으로 → [랭킹 학년대] 이름·학년 바꿔 저장
// → [도움말 번역] ru 고쳐 저장 → [운영 설정] Wi-Fi 저장 → QR. DISPLAY + ImageMagick `import` 가 있으면 screenshots/ 에 화면 저장.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:cg_teacher_desktop/src/api/api_client.dart';
import 'package:cg_teacher_desktop/src/app.dart';
import 'package:cg_teacher_desktop/src/engine/program_dir.dart';
import 'package:cg_teacher_desktop/src/engine/server_engine.dart';
import 'package:cg_teacher_desktop/src/state/prefs.dart';
import 'package:cg_teacher_desktop/src/state/app_options.dart';
import 'package:cg_teacher_desktop/src/state/providers.dart';
import 'package:cg_teacher_desktop/src/widgets/file_pickers.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

class _Pickers extends FilePickers {
  UploadFile? image, file;
  String? saveTo;
  final List<Uri> opened = [];
  @override
  Future<UploadFile?> pickImage({String field = 'file'}) async => image;
  @override
  Future<UploadFile?> pickFile(List<XTypeGroup> types, {String field = 'file', String contentType = 'application/octet-stream', int? maxBytes}) async => file;
  @override
  Future<String?> saveLocation(String suggestedName, List<XTypeGroup> types) async => saveTo;
  @override
  Future<bool> openUrl(Uri url) async {
    opened.add(url);
    return true;
  }
}

Future<int> _freePort() async {
  final s = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  final port = s.port;
  await s.close();
  return port;
}

Future<(int, String, Map<String, String>)> _get(String url) async {
  final c = HttpClient()..findProxy = ((_) => 'DIRECT');
  try {
    final req = await c.getUrl(Uri.parse(url));
    req.followRedirects = false;
    final res = await req.close();
    final text = await utf8.decodeStream(res);
    final hs = <String, String>{};
    res.headers.forEach((k, v) => hs[k] = v.join(', '));
    return (res.statusCode, text, hs);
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
  await Future<void>.delayed(const Duration(milliseconds: 500));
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

Future<void> _untilAsync(WidgetTester t, Future<bool> Function() cond, {Duration timeout = const Duration(seconds: 15), String what = ''}) async {
  final end = DateTime.now().add(timeout);
  while (DateTime.now().isBefore(end)) {
    await t.pump();
    if (await cond()) return;
    await Future<void>.delayed(const Duration(milliseconds: 150));
  }
  fail('시간 안에 되지 않음: $what');
}

bool _has(Finder f) => f.evaluate().isNotEmpty;

/// 입력칸에 글자 넣기 (key 가 TextField 이거나 그 바깥 위젯). controller 에 직접 넣는다(app_test.dart 와 같은 이유).
Future<void> _type(WidgetTester t, Finder f, String text) async {
  await _reveal(t, f);
  final tf = f.evaluate().single.widget is TextField ? f : find.descendant(of: f, matching: find.byType(TextField));
  t.widget<TextField>(tf).controller!.text = text;
  await t.pump();
}

/// 지연 생성되는 ListView 안의 위젯이면 보일 때까지 내린다(관리자 화면의 첫 Scrollable).
Future<void> _reveal(WidgetTester t, Finder f) async {
  if (f.evaluate().isNotEmpty) return;
  final scroll = find.descendant(of: find.byKey(const Key('admin-shell')), matching: find.byType(Scrollable));
  final nav = find.descendant(of: find.byKey(const Key('admin-nav')), matching: find.byType(Scrollable)).evaluate().toSet();
  final cands = scroll.evaluate().where((e) {
    final w = e.widget as Scrollable;
    return !nav.contains(e) && w.axisDirection == AxisDirection.down && w.physics is! NeverScrollableScrollPhysics;
  }).toList();
  if (cands.isEmpty) return;
  // 화면 본문 ListView = 가장 높은 세로 Scrollable (메뉴 목록 제외). 아래로, 안 되면 위로.
  cands.sort((a, b) => (b.size?.height ?? 0).compareTo(a.size?.height ?? 0));
  final body = cands.first;
  for (final delta in [250.0, -250.0]) {
    try {
      await t.scrollUntilVisible(f, delta, scrollable: find.byElementPredicate((x) => x == body), maxScrolls: 80);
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

Future<Uint8List> _makePng() async {
  final rec = ui.PictureRecorder();
  final c = Canvas(rec);
  c.drawRect(const Rect.fromLTWH(0, 0, 160, 64), Paint()..color = const Color(0xFF1B6B33));
  c.drawCircle(const Offset(40, 32), 22, Paint()..color = const Color(0xFFFFD54F));
  final img = await rec.endRecording().toImage(160, 64);
  final bd = await img.toByteData(format: ui.ImageByteFormat.png);
  return bd!.buffer.asUint8List();
}

Future<void> _go(WidgetTester t, String menu, Key ready) async {
  await _tap(t, find.byKey(Key('nav-$menu')));
  await _until(t, () => _has(find.byKey(ready)), what: '$menu 화면');
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('협찬·홍보 + 미리보기 + 학년대 + 도움말 번역 + Wi-Fi (실제 서버)', (t) async {
    final tmp = Directory.systemTemp.createTempSync('cg_teacher_it2_');
    final port = await _freePort();
    final pickers = _Pickers();
    // buildTeacherApp 과 같은 조립 + 파일 창만 바꿔 끼움 (ProviderScope 를 겹치면 엔진 override 가 안 보이므로 한 scope 에)
    final opts = AppOptions(dataDir: tmp.path, port: port);
    final engine = await ServerEngine.spawn();
    final info = await engine.init(dataDir: opts.dataDir, programDir: resolveProgramDir(explicit: opts.programDir), env: opts.env);
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          engineProvider.overrideWithValue(engine),
          engineInfoProvider.overrideWithValue(info),
          appOptionsProvider.overrideWithValue(opts),
          prefsProvider.overrideWithValue(AppPrefs.load(info.dataDir)),
          filePickersProvider.overrideWithValue(pickers),
        ],
        child: const TeacherApp(),
      ),
    );

    await _until(t, () => _has(find.text('● 서버 실행 중 — 관리자 화면에서 행사를 관리하세요.')), what: '서버 시작');
    await _tap(t, find.byKey(const Key('open-admin')));
    await _until(t, () => _has(find.byKey(const Key('admin-setup-form'))), what: '최초 설정 화면');
    await _type(t, find.byKey(const Key('admin-pw')), 'teacher-pw-1');
    await _type(t, find.byKey(const Key('admin-pw2')), 'teacher-pw-1');
    await _tap(t, find.byKey(const Key('admin-submit')));
    await _until(t, () => _has(find.byKey(const Key('admin-shell'))), what: '관리자 셸');
    final container = ProviderScope.containerOf(t.element(find.byType(RootScreen)));
    final ApiClient api = container.read(apiClientProvider);

    // ---------------------------------------------------------------- 협찬·홍보: 추가 + 로고 + 노출 위치
    await _go(t, 'promo', const Key('promo-screen'));
    final promo0 = await api.get('/api/admin/promo');
    expect([for (final s in promo0['sponsors'] as List) if ((s as Map)['active'] == true) s], isEmpty, reason: '활성 협찬사 0곳이 기본(예시는 비활성)');
    final slotKey = '${((promo0['slots'] as List).first as Map)['key']}';
    pickers.image = UploadFile(filename: 'it_logo.png', bytes: await _makePng(), contentType: 'image/png');
    await _tap(t, find.byKey(const Key('promo-add-sponsor')));
    await _until(t, () => _has(find.byKey(const Key('sponsor-dialog'))), what: '협찬사 추가 창');
    await _type(t, find.byKey(const Key('sp-name')), '통합테스트 협찬');
    await _type(t, find.byKey(const Key('sp-short_text')), '테스트 문구');
    await _tap(t, find.byKey(Key('sp-slot-$slotKey')));
    await _tap(t, find.byKey(const Key('sp-active')));
    await _tap(t, find.byKey(const Key('sp-logo-pick')));
    await _until(t, () => _has(find.textContaining('새 로고: it_logo.png')), what: '로고 선택');
    await _shot(t, 'promo_sponsor_dialog');
    await _tap(t, find.byKey(const Key('sp-save')));
    await _until(t, () => !_has(find.byKey(const Key('sponsor-dialog'))), what: '협찬사 창 닫힘');
    await _reveal(t, find.text('통합테스트 협찬'));
    await _until(t, () => _has(find.text('통합테스트 협찬')), what: '협찬사 목록');
    final promo1 = await api.get('/api/admin/promo');
    final sp = (promo1['sponsors'] as List).cast<Map>().firstWhere((s) => s['name'] == '통합테스트 협찬').cast<String, Object?>();
    expect(sp['name'], '통합테스트 협찬');
    expect(sp['active'], isTrue);
    expect(sp['slots'], [slotKey]);
    expect(sp['logo_s'], isNotNull, reason: '로고 업로드');
    final logo = await api.download('${sp['logo_s']}');
    expect(logo.ok, isTrue);
    expect(logo.contentType, startsWith('image/'));
    // 학생 화면 홍보 API 에도 그 슬롯에 나온다
    final (pst, ptext, _) = await _get('http://127.0.0.1:$port/api/promo?slots=$slotKey&nocount=1');
    expect(pst, 200);
    expect(ptext, contains('통합테스트 협찬'));
    await _shot(t, 'promo');

    // ---------------------------------------------------------------- 내보내기 zip → 가져오기 zip
    final zipPath = p.join(tmp.path, 'promo_export.zip');
    pickers.saveTo = zipPath;
    await _tap(t, find.byKey(const Key('promo-export')));
    await _untilAsync(t, () async => File(zipPath).existsSync() && File(zipPath).lengthSync() > 0, what: 'zip 저장');
    await Future<void>.delayed(const Duration(milliseconds: 300));
    final zipBytes = File(zipPath).readAsBytesSync();
    expect(zipBytes.sublist(0, 2), [0x50, 0x4b], reason: 'zip 파일');
    pickers.file = UploadFile(filename: 'promo_export.zip', bytes: zipBytes, contentType: 'application/zip');
    await _tap(t, find.byKey(const Key('promo-import')));
    await _until(t, () => _has(find.byKey(const Key('confirm-ok'))), what: '가져오기 확인 창');
    await _tap(t, find.byKey(const Key('confirm-ok')));
    await _untilAsync(t, () async {
      final d = await api.get('/api/admin/promo');
      final list = [for (final s in (d['sponsors'] as List)) (s as Map)];
      return list.where((s) => s['name'] == '통합테스트 협찬').length >= 2;
    }, what: '가져오기 반영');
    final promo2 = await api.get('/api/admin/promo');
    final same = [for (final s in (promo2['sponsors'] as List)) if ((s as Map)['name'] == '통합테스트 협찬') s];
    expect(same.where((s) => s['archived'] == true), hasLength(1), reason: '기존 협찬사는 보관');
    final imported = same.firstWhere((s) => s['archived'] != true);
    expect(imported['logo_s'], isNotNull, reason: 'zip 안 로고도 가져옴');
    expect(imported['slots'], [slotKey]);
    await _reveal(t, find.byKey(const Key('promo-archived')));
    expect(find.byKey(const Key('promo-archived')), findsOneWidget, reason: '보관된 협찬사 표시');

    // ---------------------------------------------------------------- 휴대폰 화면 미리보기 (폭별)
    await _tap(t, find.byKey(const Key('open-phone-preview')));
    await _until(t, () => pickers.opened.isNotEmpty, what: '미리보기 주소');
    final pv = pickers.opened.last;
    expect(pv.host, 'localhost');
    expect(pv.path, '/admin/phone_preview');
    final (st, html, hs) = await _get(pv.replace(host: '127.0.0.1').toString());
    expect(st, 200);
    for (final w in [320, 375, 430]) {
      expect(html, contains('width="$w"'));
    }
    expect(html, contains('src="/static/admin/promo_preview.html"'));
    expect(hs['content-security-policy'], contains("frame-src 'self'"));
    expect(html, isNot(contains('http://')), reason: '외부 주소 없음');
    final (st2, _, hs2) = await _get('http://127.0.0.1:$port/admin/phone_preview?path=/');
    expect(st2, 302, reason: '표 없이는 관리자 화면으로');
    expect(hs2['location'], '/admin');
    final (st3, _, _) = await _get('http://127.0.0.1:$port/static/admin/promo_preview.html');
    expect(st3, 200, reason: 'iframe 안 페이지');

    // ---------------------------------------------------------------- 랭킹 학년대
    await _go(t, 'rank_groups', const Key('rank-groups-panel'));
    final rg0 = await api.get('/api/admin/rank_groups');
    final groups0 = rg0['groups'] as List;
    expect(groups0, isNotEmpty);
    final grades = [for (final g in rg0['grades'] as List) '$g'];
    final g0 = (groups0[0] as Map);
    // 첫 학년대 이름 바꾸기 + 마지막 학년을 첫 학년대로 옮기기
    await _type(t, find.byKey(const Key('rank-name-0')), '통합 학년대');
    final last = grades.last;
    final firstHas = (g0['grades'] as List).contains(last);
    if (!firstHas) await _tap(t, find.byKey(Key('rank-0-$last')));
    await _tap(t, find.byKey(const Key('rank-groups-save')));
    await _untilAsync(t, () async {
      final d = await api.get('/api/admin/rank_groups');
      final g = (d['groups'] as List).first as Map;
      return g['name'] == '통합 학년대' && (g['grades'] as List).contains(last);
    }, what: '학년대 저장');
    final rg1 = await api.get('/api/admin/rank_groups');
    final holders = [for (final g in rg1['groups'] as List) if (((g as Map)['grades'] as List).contains(last)) g['name']];
    expect(holders, ['통합 학년대'], reason: '한 학년은 한 학년대에만');
    await _shot(t, 'rank_groups');

    // ---------------------------------------------------------------- 도움말 번역
    await _go(t, 'help_texts', const Key('help-texts-panel'));
    final h0 = await api.get('/api/admin/help_texts');
    final key0 = '${((h0['items'] as List).first as Map)['key']}';
    await _type(t, find.byKey(Key('help-$key0-ru')), 'Тестовая помощь');
    await _tap(t, find.byKey(const Key('help-texts-save')));
    await _untilAsync(t, () async {
      final d = await api.get('/api/admin/help_texts');
      final it = (d['items'] as List).cast<Map>().firstWhere((x) => x['key'] == key0);
      return it['ru'] == 'Тестовая помощь' && it['custom'] == true;
    }, what: '도움말 번역 저장');
    await _reveal(t, find.byKey(Key('help-reset-$key0')));
    await _until(t, () => _has(find.byKey(Key('help-reset-$key0'))), what: '관리자 수정값 표시');
    await _shot(t, 'help_texts');

    // ---------------------------------------------------------------- 운영 설정: Wi-Fi
    await _go(t, 'operation', const Key('op-mode-panel'));
    await _shot(t, 'operation_settings');
    await _type(t, find.byKey(const Key('wifi-ssid')), 'Academy_IT');
    await _type(t, find.byKey(const Key('wifi-password')), 'it-pass-1234');
    await _tap(t, find.byKey(const Key('wifi-save')));
    await _untilAsync(t, () async {
      final d = await api.get('/api/admin/settings');
      return (d['settings'] as Map)['wifi_ssid'] == 'Academy_IT';
    }, what: 'Wi-Fi 저장');
    await _reveal(t, find.byKey(const Key('wifi-qr')));
    await _until(t, () => _has(find.byKey(const Key('wifi-qr'))), what: 'Wi-Fi QR');
    final qr = await api.download('/api/admin/wifi_qr.png');
    expect(qr.ok, isTrue);
    expect(qr.contentType, 'image/png');
    await t.ensureVisible(find.byKey(const Key('wifi-qr')));
    await _shot(t, 'operation_wifi_qr');

    await container.read(serverControllerProvider.notifier).shutdown();
    await t.pump();
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });
}
