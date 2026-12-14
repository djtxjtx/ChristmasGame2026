// 통합 테스트 (Linux 데스크톱, 실제 내장 서버 isolate + 실제 HTTP + 실제 SQLite):
// 미니게임 관리 · NFC 태그 관리 · 상품 · 학년·단계.
//
//   cd christmas_game/apps/teacher_desktop
//   xvfb-run -n 82 -s "-screen 0 1600x1100x24" flutter test integration_test/catalog_flows_test.dart -d linux
//
// 파일 창·브라우저는 filePickersProvider 를 바꿔 끼워 대신한다(그 밖은 모두 실제).
// 흐름: 데이터 폴더 games_extra/ 에 검증 규칙 없는 모듈을 넣고 앱 시작 → 관리자 최초 비밀번호 →
//  [미니게임] 그 모듈로 게임 추가 → 켜기 = 서버 거부(오류 창) / 정상 게임 끄기·켜기 → 수정: 아이콘 이모지(학생 웹 아틀라스) + 아이콘 이미지 업로드
//            + 그림 카드 문구·Русский·中文 고쳐 저장 → 서버 값 확인
//  [NFC 태그] 태그 추가(게임 연결) → 등록 도우미 QR 만들기(토큰·QR PNG) → URL CSV 저장
//  [상품] 사진(PNG) 올리며 상품 등록 → 서버 사진(/media) 확인
//  [학년·단계] 초3 을 LV1 으로 옮겨 저장 → 서버 값 확인
// DISPLAY + ImageMagick `import` 가 있으면 screenshots/ 에 화면 저장.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:cg_teacher_desktop/src/api/api_client.dart';
import 'package:cg_teacher_desktop/src/app.dart';
import 'package:cg_teacher_desktop/src/engine/program_dir.dart';
import 'package:cg_teacher_desktop/src/engine/server_engine.dart';
import 'package:cg_teacher_desktop/src/state/app_options.dart';
import 'package:cg_teacher_desktop/src/state/prefs.dart';
import 'package:cg_teacher_desktop/src/state/providers.dart';
import 'package:cg_teacher_desktop/src/widgets/file_pickers.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

class _Pickers extends FilePickers {
  UploadFile? image;
  String? saveTo;
  final List<Uri> opened = [];
  @override
  Future<UploadFile?> pickImage({String field = 'file'}) async => image;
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
  await Future<void>.delayed(const Duration(milliseconds: 600));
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

/// 입력칸에 글자 넣기 (controller 에 직접 — app_test.dart 와 같은 이유)
Future<void> _type(WidgetTester t, Finder f, String text) async {
  final tf = f.evaluate().single.widget is TextField ? f : find.descendant(of: f, matching: find.byType(TextField));
  final w = t.widget<TextField>(tf);
  w.controller!.text = text;
  w.onChanged?.call(text);
  await t.pump();
}

Future<void> _tap(WidgetTester t, Finder f) async {
  await t.ensureVisible(f);
  await t.pump();
  await t.tap(f);
  await t.pump();
}

Future<void> _go(WidgetTester t, String menu, Key ready) async {
  await _tap(t, find.byKey(Key('nav-$menu')));
  await _until(t, () => _has(find.byKey(ready)), what: '$menu 화면');
}

/// 오류 창(showErrorDialog)을 닫는다
Future<void> _closeAlert(WidgetTester t) async {
  await _tap(t, find.widgetWithText(FilledButton, '확인').last);
  await _until(t, () => !_has(find.byType(AlertDialog)), what: '알림 창 닫기');
}

Future<Uint8List> _makePng(Color color) async {
  final rec = ui.PictureRecorder();
  final c = Canvas(rec);
  c.drawRect(const Rect.fromLTWH(0, 0, 128, 128), Paint()..color = color);
  c.drawCircle(const Offset(64, 64), 40, Paint()..color = const Color(0xFFFFD54F));
  final img = await rec.endRecording().toImage(128, 128);
  final bd = await img.toByteData(format: ui.ImageByteFormat.png);
  return bd!.buffer.asUint8List();
}

Map<String, Object?> _game(ApiResult r, String id) => ((r['games'] as List).cast<Map>().firstWhere((g) => g['id'] == id)).cast<String, Object?>();

/// packages/games/_template 를 복사해 검증 규칙(validation)만 뺀 "사용 불가" 모듈을 데이터 폴더 games_extra/ 에 만든다
void _makeInvalidModule(String dataDir) {
  var d = Directory.current.path;
  String? tpl;
  for (var i = 0; i < 8 && tpl == null; i++) {
    for (final c in [p.join(d, 'packages', 'games', '_template'), p.join(d, 'christmas_game', 'packages', 'games', '_template')]) {
      if (File(p.join(c, 'manifest.json')).existsSync()) tpl = c;
    }
    d = p.dirname(d);
  }
  if (tpl == null) fail('packages/games/_template 를 찾지 못함');
  final dest = Directory(p.join(dataDir, 'games_extra', 'it_novalid'))..createSync(recursive: true);
  for (final e in Directory(tpl).listSync()) {
    if (e is File) e.copySync(p.join(dest.path, p.basename(e.path)));
  }
  final mf = File(p.join(dest.path, 'manifest.json'));
  final m = (jsonDecode(mf.readAsStringSync()) as Map).cast<String, Object?>()
    ..remove('validation')
    ..['module'] = 'it_novalid'
    ..['title'] = '검증 없는 시험 모듈';
  mf.writeAsStringSync(jsonEncode(m));
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('미니게임 · NFC 태그 · 상품 · 학년·단계 (실제 서버)', (t) async {
    final tmp = Directory.systemTemp.createTempSync('cg_teacher_it_cat_');
    _makeInvalidModule(tmp.path);
    final port = await _freePort();
    final pickers = _Pickers();
    // buildTeacherApp 과 같은 조립 + 파일 창만 바꿔 끼움 (ProviderScope 를 겹치면 엔진 override 가 안 보이므로 한 scope 에)
    final opts = AppOptions(dataDir: tmp.path, port: port);
    final engine = await ServerEngine.spawn();
    final info = await engine.init(
      dataDir: opts.dataDir,
      programDir: resolveProgramDir(explicit: opts.programDir),
      env: opts.env,
    );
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

    // ================================================================ 미니게임 관리
    await _go(t, 'games', const Key('games-table'));
    final g0 = await api.get('/api/admin/games');
    final games0 = (g0['games'] as List).cast<Map>();
    expect(games0, isNotEmpty, reason: '초기 구성안 게임');
    final gid = '${games0.first['id']}';
    expect(_has(find.byKey(Key('game-row-$gid'))), isTrue);
    await _shot(t, '20_games');

    // (1) 검증 규칙 없는 모듈 → 추가는 되지만 켜기는 서버가 거부(오류 창)
    final mods = await api.get('/api/admin/modules');
    final bad = (mods['modules'] as List).cast<Map>().firstWhere((m) => m['module'] == 'it_novalid');
    expect(bad['valid'], isFalse);
    await _tap(t, find.byKey(const Key('game-add-module')));
    await t.pumpAndSettle();
    await t.tap(find.text('검증 없는 시험 모듈 [it_novalid] (사용 불가)').last);
    await t.pumpAndSettle();
    await _type(t, find.byKey(const Key('game-add-name')), '시험 게임');
    await _tap(t, find.byKey(const Key('game-add')));
    await _until(t, () => _has(find.text('시험 게임')), what: '게임 추가');
    final g1 = await api.get('/api/admin/games');
    final badId = '${(g1['games'] as List).cast<Map>().firstWhere((g) => g['name'] == '시험 게임')['id']}';
    expect(_game(g1, badId)['active'], isFalse);
    expect(_has(find.byKey(Key('game-module-errors-$badId'))), isTrue, reason: '모듈 오류 표시');
    await _tap(t, find.byKey(Key('game-toggle-$badId')));
    await _until(t, () => _has(find.textContaining('결과 검증 규칙이 없거나')), what: '활성화 거부 오류 창');
    await _shot(t, '21_games_validation_error');
    await _closeAlert(t);
    expect(_game(await api.get('/api/admin/games'), badId)['active'], isFalse);

    // (2) 정상 게임: 끄기 ↔ 켜기 (학생 기록이 없으면 확인 창 없이)
    final wasActive = _game(g1, gid)['active'] == true;
    await _tap(t, find.byKey(Key('game-toggle-$gid')));
    await _untilAsync(t, () async => _game(await api.get('/api/admin/games'), gid)['active'] == !wasActive, what: '게임 상태 바꾸기');
    if (wasActive) {
      await _until(t, () => _has(find.byKey(Key('game-toggle-$gid'))) && _has(find.byKey(Key('game-state-$gid'))), what: '표 새로 고침');
      await _tap(t, find.byKey(Key('game-toggle-$gid')));
      await _untilAsync(t, () async => _game(await api.get('/api/admin/games'), gid)['active'] == true, what: '게임 다시 켜기');
    }

    // (3) 수정: 아이콘 이모지 + 아이콘 이미지 + 그림 카드(ko·ru·zh)
    await _until(t, () => _has(find.byKey(Key('game-edit-$gid'))), what: '수정 버튼');
    await _tap(t, find.byKey(Key('game-edit-$gid')));
    await _until(t, () => _has(find.byKey(const Key('game-edit-dialog'))), what: '수정 창');
    await _tap(t, find.byKey(const Key('game-icon-pick')));
    await _until(t, () => _has(find.byKey(const Key('emoji-🎅'))), what: '이모지 고르기 창');
    await _shot(t, '22_emoji_picker');
    await _tap(t, find.byKey(const Key('emoji-🎅')));
    await _until(t, () => !_has(find.byKey(const Key('emoji-picker'))), what: '이모지 선택');
    pickers.image = UploadFile(filename: 'icon.png', bytes: await _makePng(const Color(0xFFB71C1C)), contentType: 'image/png');
    await _tap(t, find.byKey(const Key('game-icon-upload')));
    await _until(t, () => _has(find.byKey(const Key('game-icon-image'))), what: '아이콘 이미지 업로드');
    await _type(t, find.byKey(const Key('card-text-0')), '선물을 받아요');
    await _type(t, find.byKey(const Key('card-ru-0')), 'Лови подарки');
    await _type(t, find.byKey(const Key('card-zh-0')), '接礼物');
    await _shot(t, '23_game_edit');
    await _tap(t, find.byKey(const Key('game-save')));
    await _until(t, () => !_has(find.byKey(const Key('game-edit-dialog'))), what: '수정 저장');
    final g2 = _game(await api.get('/api/admin/games'), gid);
    expect(g2['icon_emoji'], '🎅');
    expect(g2['icon_url'], isNotNull);
    expect(g2['howto_cards_custom'], isTrue);
    final c0 = ((g2['howto_cards'] as List).first as Map);
    expect(c0['text'], '선물을 받아요');
    expect(c0['text_ru'], 'Лови подарки');
    expect(c0['text_zh'], '接礼物');
    final icon = await api.download('${g2['icon_url']}');
    expect(icon.ok, isTrue);
    expect(icon.contentType, startsWith('image/'));

    // ================================================================ NFC 태그 관리
    await _go(t, 'tags', const Key('tags-table'));
    await _type(t, find.byKey(const Key('tag-add-code')), 'ITTAG1');
    await _type(t, find.byKey(const Key('tag-add-name')), '통합 태그');
    await _tap(t, find.byKey(const Key('tag-add-target')));
    await t.pumpAndSettle();
    await t.tap(find.text('${g2['name']}').last);
    await t.pumpAndSettle();
    await _tap(t, find.byKey(const Key('tag-add')));
    await _until(t, () => _has(find.byKey(const Key('tag-row-ITTAG1'))), what: '태그 추가');
    final tags = await api.get('/api/admin/tags');
    final tag = (tags['tags'] as List).cast<Map>().firstWhere((x) => x['code'] == 'ITTAG1');
    expect(tag['kind'], 'GAME');
    expect(tag['game_id'], gid);
    expect('${tag['url']}', endsWith('/t/ITTAG1'));
    // 등록 도우미 QR (토큰)
    await t.drag(find.byKey(const Key('tags-screen')), const Offset(0, 8000));
    await t.pump();
    await _tap(t, find.byKey(const Key('ts-start')));
    await _until(t, () => _has(find.byKey(const Key('ts-qr'))), what: '등록 도우미 QR');
    final ts = await api.get('/api/admin/tag_setup/status');
    expect(ts['token'], isNotNull);
    expect('${(ts['token'] as Map)['url']}', contains('/setup/'));
    final qr = await api.download('/api/admin/tag_setup/qr.png');
    expect(qr.ok, isTrue);
    expect(qr.bytes.sublist(1, 4), [80, 78, 71]); // PNG
    await _shot(t, '24_tags_helper');
    // URL CSV 저장 (저장 창 대신)
    pickers.saveTo = p.join(tmp.path, 'urls.csv');
    await _tap(t, find.byKey(const Key('tags-csv')));
    await _untilAsync(t, () async => File(pickers.saveTo!).existsSync() && File(pickers.saveTo!).readAsStringSync().contains('ITTAG1'), what: 'URL CSV 저장');
    expect(File(pickers.saveTo!).readAsStringSync(), contains('ITTAG1'));
    await _shot(t, '25_tags_table');

    // ================================================================ 상품 (사진 업로드)
    await _go(t, 'products', const Key('products-screen'));
    await _tap(t, find.byKey(const Key('product-new')));
    await _until(t, () => _has(find.byKey(const Key('product-dialog'))), what: '상품 등록 창');
    await _type(t, find.byKey(const Key('product-name')), '통합 테스트 선물');
    await _type(t, find.byKey(const Key('product-price')), '45');
    await _type(t, find.byKey(const Key('product-stock')), '6');
    await _type(t, find.byKey(const Key('product-limit')), '2');
    pickers.image = UploadFile(filename: 'gift.png', bytes: await _makePng(const Color(0xFF1B6B33)), contentType: 'image/png');
    await _tap(t, find.byKey(const Key('product-photo')));
    await _until(t, () => _has(find.byKey(const Key('product-photo-name'))), what: '사진 고르기');
    await _shot(t, '26_product_dialog');
    await _tap(t, find.byKey(const Key('product-save')));
    await _until(t, () => !_has(find.byKey(const Key('product-dialog'))), what: '상품 저장');
    final pr = await api.get('/api/admin/products');
    final prod = (pr['products'] as List).cast<Map>().firstWhere((x) => x['name'] == '통합 테스트 선물');
    expect(prod['price'], 45);
    expect(prod['stock'], 6);
    expect(prod['per_student_limit'], 2);
    expect(prod['image'], isNotNull, reason: '사진 업로드');
    final photo = await api.download('${prod['image']}');
    expect(photo.ok, isTrue);
    await _until(t, () => _has(find.byKey(Key('product-row-${prod['id']}'))), what: '상품 표');
    await _shot(t, '27_products');

    // ================================================================ 학년·단계
    await _go(t, 'levels', const Key('levels-table'));
    final lv0 = await api.get('/api/admin/levels');
    final levels0 = (lv0['levels'] as List).cast<Map>();
    final k0 = '${levels0.first['key']}';
    final g3 = '${(lv0['grade_groups'] as List).cast<Map>().first['grades'][2]}'; // 첫 학년 묶음의 세 번째 학년
    expect((levels0.first['grades'] as List).contains(g3), isFalse);
    await _tap(t, find.byKey(Key('grade-$k0-$g3')));
    await _type(t, find.byKey(Key('level-name-$k0')), '저학년 모험');
    await _tap(t, find.byKey(const Key('levels-save')));
    await _untilAsync(t, () async {
      final lv = await api.get('/api/admin/levels');
      final first = (lv['levels'] as List).cast<Map>().first;
      return first['name'] == '저학년 모험' && (first['grades'] as List).contains(g3);
    }, what: '단계 구성 저장');
    final lv1 = await api.get('/api/admin/levels');
    final others = [for (final x in (lv1['levels'] as List).cast<Map>().skip(1)) ...(x['grades'] as List)];
    expect(others.contains(g3), isFalse, reason: '한 학년은 한 단계에만');
    await _shot(t, '28_levels');

    // 정리
    await container.read(serverControllerProvider.notifier).shutdown();
    await t.pump();
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });
}
